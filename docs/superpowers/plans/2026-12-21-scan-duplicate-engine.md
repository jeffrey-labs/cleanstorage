# Scan Duplicate Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Swift Package and CLI that scans a given path, finds exact duplicate files, and reports trustworthy reclaimable space.

**Architecture:** `CleanStorageCore` enumerates files into memory, filters duplicates by size, partial hash, then full SHA256, and accounts reclaimable space by hard-link and APFS clone identity. The `cleanstorage` executable only parses arguments and prints text or JSON.

**Tech Stack:** Swift 6, macOS 14+, Swift Package Manager, XCTest, CryptoKit, Foundation, Darwin

**Spec:** `docs/superpowers/specs/2026-12-21-scan-duplicate-engine-design.md`

**Commit rule:** Each task ends with a commit step. Only run those commits if the user has asked for commits; otherwise stop after the passing tests and leave the commit step unchecked.

---

## File Structure

| Path | Responsibility |
|---|---|
| `.gitignore` | Ignore `.build/`, `.swiftpm/`, Xcode user data |
| `Package.swift` | Package, library, executable, tests, macOS 14 |
| `Sources/CleanStorageCore/ScanModels.swift` | Public result types and `ScanFailure` |
| `Sources/CleanStorageCore/ScanCancellation.swift` | Cooperative cancellation flag |
| `Sources/CleanStorageCore/ScanReport.swift` | Text and JSON rendering |
| `Sources/CleanStorageCore/FileHasher.swift` | Partial hash and full SHA256 |
| `Sources/CleanStorageCore/DatalessDetector.swift` | Injectable dataless detection |
| `Sources/CleanStorageCore/FileMetadataReader.swift` | Resource keys, identity, allocated size, flags |
| `Sources/CleanStorageCore/FileEnumerator.swift` | Directory walk, symlink follow, cycle guard |
| `Sources/CleanStorageCore/DuplicateFinder.swift` | Three-stage duplicate grouping |
| `Sources/CleanStorageCore/SpaceAccountant.swift` | Storage-object reclaimable bytes |
| `Sources/CleanStorageCore/ScanEngine.swift` | Orchestrates enumerate → find → account |
| `Sources/cleanstorage/CleanStorageCLI.swift` | CLI entry, exit codes, SIGINT |
| `Tests/CleanStorageCoreTests/TestSupport.swift` | Temporary directory helpers |
| `Tests/CleanStorageCoreTests/ScanReportTests.swift` | Text/JSON equivalence |
| `Tests/CleanStorageCoreTests/FileHasherTests.swift` | Partial vs full hash |
| `Tests/CleanStorageCoreTests/FileEnumeratorTests.swift` | Walk, skip, symlink, dataless |
| `Tests/CleanStorageCoreTests/DuplicateFinderTests.swift` | Size and hash grouping |
| `Tests/CleanStorageCoreTests/SpaceAccountantTests.swift` | Hard links, clones, keep-one rule |
| `Tests/CleanStorageCoreTests/ScanEngineTests.swift` | End-to-end scan of temp trees |
| `README.md` | How to build and run the CLI |

Locked type names used by every later task:

- `FileRecord`, `SkippedItem`, `DatalessItem`, `DuplicateFile`, `DuplicateGroup`, `ScanResult`
- `ScanFailure.pathNotFound`, `ScanFailure.invalidInput`, `ScanFailure.interrupted`
- `ScanCancellation`, `ScanEngine.scan(path:)`
- `ScanReport.text(_:)`, `ScanReport.json(_:)`
- `FileHasher.partialDigest(path:logicalSize:)`, `FileHasher.fullDigest(path:)`
- `DatalessDetecting`, `SystemDatalessDetector`
- `FileEnumerator.enumerate(path:)`
- `DuplicateFinder.findDuplicates(in:)`
- `SpaceAccountant.apply(groups:records:)`

---

### Task 1: Package scaffold

**Files:**
- Create: `.gitignore`
- Create: `Package.swift`
- Create: `Sources/CleanStorageCore/ScanModels.swift`
- Create: `Sources/cleanstorage/CleanStorageCLI.swift`
- Create: `Tests/CleanStorageCoreTests/ScaffoldTests.swift`
- Modify: `README.md`

- [ ] **Step 1: Write the failing scaffold test**

Create `Tests/CleanStorageCoreTests/ScaffoldTests.swift`:

```swift
import XCTest
@testable import CleanStorageCore

final class ScaffoldTests: XCTestCase {
    func testScanResultStartsEmpty() {
        let result = ScanResult(
            groups: [],
            skipped: [],
            dataless: [],
            reclaimableBytes: 0,
            scannedFileCount: 0
        )
        XCTAssertEqual(result.groups, [])
        XCTAssertEqual(result.reclaimableBytes, 0)
        XCTAssertEqual(result.scannedFileCount, 0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter ScaffoldTests`
Expected: FAIL because `Package.swift` or `ScanResult` does not exist.

- [ ] **Step 3: Write the package, ignore file, models, and CLI stub**

Create `.gitignore`:

```
.build/
.swiftpm/
xcuserdata/
DerivedData/
.DS_Store
```

Create `Package.swift`:

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CleanStorage",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CleanStorageCore", targets: ["CleanStorageCore"]),
        .executable(name: "cleanstorage", targets: ["cleanstorage"])
    ],
    targets: [
        .target(name: "CleanStorageCore"),
        .executableTarget(
            name: "cleanstorage",
            dependencies: ["CleanStorageCore"]
        ),
        .testTarget(
            name: "CleanStorageCoreTests",
            dependencies: ["CleanStorageCore"]
        )
    ]
)
```

Create `Sources/CleanStorageCore/ScanModels.swift`:

```swift
import Foundation

public struct FileRecord: Equatable, Sendable {
    public var path: String
    public var logicalSize: Int64
    public var allocatedSize: Int64
    public var volumeIdentifier: String
    public var fileResourceIdentifier: String
    public var linkCount: Int
    public var fileContentIdentifier: Int64?

    public init(
        path: String,
        logicalSize: Int64,
        allocatedSize: Int64,
        volumeIdentifier: String,
        fileResourceIdentifier: String,
        linkCount: Int,
        fileContentIdentifier: Int64?
    ) {
        self.path = path
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.volumeIdentifier = volumeIdentifier
        self.fileResourceIdentifier = fileResourceIdentifier
        self.linkCount = linkCount
        self.fileContentIdentifier = fileContentIdentifier
    }

    public var cloneDetectionAvailable: Bool {
        fileContentIdentifier != nil
    }
}

public struct SkippedItem: Equatable, Codable, Sendable {
    public var path: String
    public var reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

public struct DatalessItem: Equatable, Codable, Sendable {
    public var path: String
    public var logicalSize: Int64

    public init(path: String, logicalSize: Int64) {
        self.path = path
        self.logicalSize = logicalSize
    }
}

public struct DuplicateFile: Equatable, Codable, Sendable {
    public var path: String
    public var logicalSize: Int64
    public var allocatedSize: Int64

    public init(path: String, logicalSize: Int64, allocatedSize: Int64) {
        self.path = path
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
    }
}

public struct DuplicateGroup: Equatable, Codable, Sendable {
    public var sha256: String
    public var logicalSize: Int64
    public var reclaimableBytes: Int64
    public var files: [DuplicateFile]
    public var cloneDetectionUnavailable: Bool

    public init(
        sha256: String,
        logicalSize: Int64,
        reclaimableBytes: Int64,
        files: [DuplicateFile],
        cloneDetectionUnavailable: Bool
    ) {
        self.sha256 = sha256
        self.logicalSize = logicalSize
        self.reclaimableBytes = reclaimableBytes
        self.files = files
        self.cloneDetectionUnavailable = cloneDetectionUnavailable
    }
}

public struct ScanResult: Equatable, Codable, Sendable {
    public var groups: [DuplicateGroup]
    public var skipped: [SkippedItem]
    public var dataless: [DatalessItem]
    public var reclaimableBytes: Int64
    public var scannedFileCount: Int

    public init(
        groups: [DuplicateGroup],
        skipped: [SkippedItem],
        dataless: [DatalessItem],
        reclaimableBytes: Int64,
        scannedFileCount: Int
    ) {
        self.groups = groups
        self.skipped = skipped
        self.dataless = dataless
        self.reclaimableBytes = reclaimableBytes
        self.scannedFileCount = scannedFileCount
    }
}

public enum ScanFailure: Error, Equatable, Sendable {
    case pathNotFound(String)
    case invalidInput(String)
    case interrupted
}

public struct EnumerationResult: Equatable, Sendable {
    public var files: [FileRecord]
    public var skipped: [SkippedItem]
    public var dataless: [DatalessItem]

    public init(files: [FileRecord], skipped: [SkippedItem], dataless: [DatalessItem]) {
        self.files = files
        self.skipped = skipped
        self.dataless = dataless
    }
}
```

Create `Sources/cleanstorage/CleanStorageCLI.swift`:

```swift
import Foundation

@main
enum CleanStorageCLI {
    static func main() {
        FileHandle.standardError.write(Data("cleanstorage scaffold\n".utf8))
        exit(1)
    }
}
```

Replace `README.md` with:

```markdown
# cleanstorage

Mac duplicate-file scanner. Phase 1 is a Swift Package plus CLI.

```bash
swift build
swift test
swift run cleanstorage scan <path>
swift run cleanstorage scan <path> --json
```
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter ScaffoldTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add .gitignore Package.swift README.md Sources Tests
git commit -m "$(cat <<'EOF'
Add the Swift package scaffold for the duplicate scan engine.

EOF
)"
```

---

### Task 2: Scan report text and JSON

**Files:**
- Create: `Sources/CleanStorageCore/ScanReport.swift`
- Create: `Tests/CleanStorageCoreTests/ScanReportTests.swift`
- Delete: `Tests/CleanStorageCoreTests/ScaffoldTests.swift`

- [ ] **Step 1: Write the failing test**

Create `Tests/CleanStorageCoreTests/ScanReportTests.swift`:

```swift
import XCTest
@testable import CleanStorageCore

final class ScanReportTests: XCTestCase {
    func testTextAndJSONDescribeTheSameResult() throws {
        let result = ScanResult(
            groups: [
                DuplicateGroup(
                    sha256: "abc123",
                    logicalSize: 4,
                    reclaimableBytes: 4096,
                    files: [
                        DuplicateFile(path: "/tmp/a.txt", logicalSize: 4, allocatedSize: 4096),
                        DuplicateFile(path: "/tmp/b.txt", logicalSize: 4, allocatedSize: 4096)
                    ],
                    cloneDetectionUnavailable: false
                )
            ],
            skipped: [SkippedItem(path: "/tmp/denied", reason: "permissionDenied")],
            dataless: [DatalessItem(path: "/tmp/cloud.txt", logicalSize: 20)],
            reclaimableBytes: 4096,
            scannedFileCount: 2
        )

        let text = ScanReport.text(result)
        let json = try ScanReport.json(result)
        let decoded = try JSONDecoder().decode(ScanResult.self, from: Data(json.utf8))

        XCTAssertEqual(decoded, result)
        XCTAssertTrue(text.contains("scannedFileCount: 2"))
        XCTAssertTrue(text.contains("reclaimableBytes: 4096"))
        XCTAssertTrue(text.contains("sha256: abc123"))
        XCTAssertTrue(text.contains("/tmp/a.txt"))
        XCTAssertTrue(text.contains("/tmp/b.txt"))
        XCTAssertTrue(text.contains("/tmp/denied"))
        XCTAssertTrue(text.contains("permissionDenied"))
        XCTAssertTrue(text.contains("/tmp/cloud.txt"))
        XCTAssertFalse(text.contains("cloneDetectionUnavailable: true"))
    }

    func testJSONIncludesCloneDetectionFlagWhenNeeded() throws {
        let result = ScanResult(
            groups: [
                DuplicateGroup(
                    sha256: "def456",
                    logicalSize: 8,
                    reclaimableBytes: 0,
                    files: [
                        DuplicateFile(path: "/tmp/c.txt", logicalSize: 8, allocatedSize: 4096),
                        DuplicateFile(path: "/tmp/d.txt", logicalSize: 8, allocatedSize: 4096)
                    ],
                    cloneDetectionUnavailable: true
                )
            ],
            skipped: [],
            dataless: [],
            reclaimableBytes: 0,
            scannedFileCount: 2
        )

        let json = try ScanReport.json(result)
        XCTAssertTrue(json.contains("\"cloneDetectionUnavailable\" : true") || json.contains("\"cloneDetectionUnavailable\": true"))
        XCTAssertTrue(ScanReport.text(result).contains("cloneDetectionUnavailable: true"))
    }
}
```

Delete `Tests/CleanStorageCoreTests/ScaffoldTests.swift`.

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter ScanReportTests`
Expected: FAIL with `ScanReport` not found.

- [ ] **Step 3: Write minimal implementation**

Create `Sources/CleanStorageCore/ScanReport.swift`:

```swift
import Foundation

public enum ScanReport {
    public static func json(_ result: ScanResult) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(result)
        return String(decoding: data, as: UTF8.self)
    }

    public static func text(_ result: ScanResult) -> String {
        var lines: [String] = [
            "scannedFileCount: \(result.scannedFileCount)",
            "reclaimableBytes: \(result.reclaimableBytes)",
            "groups: \(result.groups.count)"
        ]

        for (index, group) in result.groups.enumerated() {
            lines.append("group \(index + 1):")
            lines.append("  sha256: \(group.sha256)")
            lines.append("  logicalSize: \(group.logicalSize)")
            lines.append("  reclaimableBytes: \(group.reclaimableBytes)")
            if group.cloneDetectionUnavailable {
                lines.append("  cloneDetectionUnavailable: true")
            }
            for file in group.files {
                lines.append("  file: \(file.path)")
            }
        }

        lines.append("skipped: \(result.skipped.count)")
        for item in result.skipped {
            lines.append("  skipped: \(item.path) reason=\(item.reason)")
        }

        lines.append("dataless: \(result.dataless.count)")
        for item in result.dataless {
            lines.append("  dataless: \(item.path) logicalSize=\(item.logicalSize)")
        }

        return lines.joined(separator: "\n")
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter ScanReportTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/CleanStorageCore/ScanReport.swift Tests/CleanStorageCoreTests
git commit -m "$(cat <<'EOF'
Render scan results as matching text and JSON reports.

EOF
)"
```

---

### Task 3: Partial and full hashing

**Files:**
- Create: `Sources/CleanStorageCore/FileHasher.swift`
- Create: `Tests/CleanStorageCoreTests/FileHasherTests.swift`
- Create: `Tests/CleanStorageCoreTests/TestSupport.swift`

- [ ] **Step 1: Write the failing test**

Create `Tests/CleanStorageCoreTests/TestSupport.swift`:

```swift
import Foundation
import XCTest

enum TestSupport {
    static func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cleanstorage-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func write(_ url: URL, data: Data) throws {
        try data.write(to: url)
    }

    static func write(_ url: URL, string: String) throws {
        try write(url, data: Data(string.utf8))
    }
}
```

Create `Tests/CleanStorageCoreTests/FileHasherTests.swift`:

```swift
import XCTest
@testable import CleanStorageCore

final class FileHasherTests: XCTestCase {
    func testSmallFilePartialDigestEqualsFullDigest() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("small.txt")
        try TestSupport.write(file, string: "hello-duplicate")

        let partial = try FileHasher.partialDigest(path: file.path, logicalSize: 15)
        let full = try FileHasher.fullDigest(path: file.path)
        XCTAssertEqual(partial, full)
        XCTAssertEqual(full.count, 64)
    }

    func testSameSizeDifferentTailProducesDifferentPartialDigest() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let prefix = Data(repeating: 0x11, count: 70_000)
        var left = prefix
        left.append(Data(repeating: 0x22, count: 70_000))
        var right = prefix
        right.append(Data(repeating: 0x33, count: 70_000))

        let leftURL = dir.appendingPathComponent("left.bin")
        let rightURL = dir.appendingPathComponent("right.bin")
        try TestSupport.write(leftURL, data: left)
        try TestSupport.write(rightURL, data: right)

        let leftPartial = try FileHasher.partialDigest(path: leftURL.path, logicalSize: Int64(left.count))
        let rightPartial = try FileHasher.partialDigest(path: rightURL.path, logicalSize: Int64(right.count))
        XCTAssertNotEqual(leftPartial, rightPartial)
    }

    func testSameHeadAndTailDifferentMiddleKeepsPartialAndChangesFull() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let head = Data(repeating: 0xAA, count: 65_536)
        let tail = Data(repeating: 0xBB, count: 65_536)
        var left = head
        left.append(Data(repeating: 0x01, count: 10_000))
        left.append(tail)
        var right = head
        right.append(Data(repeating: 0x02, count: 10_000))
        right.append(tail)

        let leftURL = dir.appendingPathComponent("left-mid.bin")
        let rightURL = dir.appendingPathComponent("right-mid.bin")
        try TestSupport.write(leftURL, data: left)
        try TestSupport.write(rightURL, data: right)

        let leftPartial = try FileHasher.partialDigest(path: leftURL.path, logicalSize: Int64(left.count))
        let rightPartial = try FileHasher.partialDigest(path: rightURL.path, logicalSize: Int64(right.count))
        XCTAssertEqual(leftPartial, rightPartial)

        let leftFull = try FileHasher.fullDigest(path: leftURL.path)
        let rightFull = try FileHasher.fullDigest(path: rightURL.path)
        XCTAssertNotEqual(leftFull, rightFull)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter FileHasherTests`
Expected: FAIL with `FileHasher` not found.

- [ ] **Step 3: Write minimal implementation**

Create `Sources/CleanStorageCore/FileHasher.swift`:

```swift
import CryptoKit
import Foundation

public enum FileHasher {
    public static let chunkSize = 65_536

    public static func partialDigest(path: String, logicalSize: Int64) throws -> String {
        if logicalSize <= Int64(chunkSize * 2) {
            return try fullDigest(path: path)
        }

        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }

        let head = try handle.read(upToCount: chunkSize) ?? Data()
        try handle.seek(toOffset: UInt64(logicalSize - Int64(chunkSize)))
        let tail = try handle.read(upToCount: chunkSize) ?? Data()

        var hasher = SHA256()
        hasher.update(data: head)
        hasher.update(data: tail)
        return hex(hasher.finalize())
    }

    public static func fullDigest(path: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter FileHasherTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/CleanStorageCore/FileHasher.swift Tests/CleanStorageCoreTests/FileHasherTests.swift Tests/CleanStorageCoreTests/TestSupport.swift
git commit -m "$(cat <<'EOF'
Hash duplicate candidates with a head-tail pass before full SHA256.

EOF
)"
```

---

### Task 4: Dataless detection and metadata reading

**Files:**
- Create: `Sources/CleanStorageCore/DatalessDetector.swift`
- Create: `Sources/CleanStorageCore/FileMetadataReader.swift`
- Create: `Sources/CleanStorageCore/ScanCancellation.swift`
- Create: `Tests/CleanStorageCoreTests/FileMetadataReaderTests.swift`

- [ ] **Step 1: Write the failing test**

Create `Tests/CleanStorageCoreTests/FileMetadataReaderTests.swift`:

```swift
import Foundation
import XCTest
@testable import CleanStorageCore

final class FileMetadataReaderTests: XCTestCase {
    func testReadsSizeAndIdentityForRegularFile() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("meta.txt")
        try TestSupport.write(file, string: "abcd")

        let metadata = try FileMetadataReader.read(url: file)
        XCTAssertEqual(metadata.path, file.path)
        XCTAssertEqual(metadata.logicalSize, 4)
        XCTAssertGreaterThan(metadata.allocatedSize, 0)
        XCTAssertFalse(metadata.volumeIdentifier.isEmpty)
        XCTAssertFalse(metadata.fileResourceIdentifier.isEmpty)
        XCTAssertFalse(metadata.isDirectory)
        XCTAssertFalse(metadata.isSymbolicLink)
        XCTAssertTrue(metadata.isRegularFile)
    }

    func testInjectedDetectorMarksFileDatalessWithoutReadingContent() throws {
        struct AlwaysDataless: DatalessDetecting {
            func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool {
                true
            }
        }

        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("cloud.txt")
        try TestSupport.write(file, string: "secret")

        let metadata = try FileMetadataReader.read(url: file)
        XCTAssertTrue(AlwaysDataless().isDataless(url: file, values: metadata.resourceValues, bsdFlags: metadata.bsdFlags))
        XCTAssertFalse(SystemDatalessDetector().isDataless(url: file, values: metadata.resourceValues, bsdFlags: metadata.bsdFlags))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter FileMetadataReaderTests`
Expected: FAIL with `FileMetadataReader` not found.

- [ ] **Step 3: Write minimal implementation**

Create `Sources/CleanStorageCore/ScanCancellation.swift`:

```swift
import Foundation

public final class ScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func throwIfCancelled() throws {
        if isCancelled {
            throw ScanFailure.interrupted
        }
    }
}
```

Create `Sources/CleanStorageCore/DatalessDetector.swift`:

```swift
import Darwin
import Foundation

public protocol DatalessDetecting: Sendable {
    func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool
}

public struct SystemDatalessDetector: DatalessDetecting {
    public init() {}

    public func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool {
        if (bsdFlags & UInt32(SF_DATALESS)) != 0 {
            return true
        }
        if values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus == .notDownloaded {
            return true
        }
        return false
    }
}
```

Create `Sources/CleanStorageCore/FileMetadataReader.swift`:

```swift
import Darwin
import Foundation

struct FileMetadata: Equatable {
    var path: String
    var logicalSize: Int64
    var allocatedSize: Int64
    var volumeIdentifier: String
    var fileResourceIdentifier: String
    var linkCount: Int
    var fileContentIdentifier: Int64?
    var isDirectory: Bool
    var isRegularFile: Bool
    var isSymbolicLink: Bool
    var bsdFlags: UInt32
    var resourceValues: URLResourceValues

    static func == (lhs: FileMetadata, rhs: FileMetadata) -> Bool {
        lhs.path == rhs.path
            && lhs.logicalSize == rhs.logicalSize
            && lhs.allocatedSize == rhs.allocatedSize
            && lhs.volumeIdentifier == rhs.volumeIdentifier
            && lhs.fileResourceIdentifier == rhs.fileResourceIdentifier
            && lhs.linkCount == rhs.linkCount
            && lhs.fileContentIdentifier == rhs.fileContentIdentifier
            && lhs.isDirectory == rhs.isDirectory
            && lhs.isRegularFile == rhs.isRegularFile
            && lhs.isSymbolicLink == rhs.isSymbolicLink
            && lhs.bsdFlags == rhs.bsdFlags
    }
}

enum FileMetadataReader {
    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .volumeIdentifierKey,
        .fileResourceIdentifierKey,
        .linkCountKey,
        .fileContentIdentifierKey,
        .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey
    ]

    static func read(url: URL) throws -> FileMetadata {
        let values = try url.resourceValues(forKeys: resourceKeys)
        var info = stat()
        let status = url.path.withCString { lstat($0, &info) }
        if status != 0 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }

        return FileMetadata(
            path: url.path,
            logicalSize: Int64(values.fileSize ?? 0),
            allocatedSize: Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0),
            volumeIdentifier: stringify(values.volumeIdentifier),
            fileResourceIdentifier: stringify(values.fileResourceIdentifier),
            linkCount: values.linkCount ?? 1,
            fileContentIdentifier: values.fileContentIdentifier,
            isDirectory: values.isDirectory ?? false,
            isRegularFile: values.isRegularFile ?? false,
            isSymbolicLink: values.isSymbolicLink ?? false,
            bsdFlags: info.st_flags,
            resourceValues: values
        )
    }

    static func stringify(_ value: (any NSCopying & NSSecureCoding & NSObjectProtocol)?) -> String {
        guard let value else { return "" }
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: value, requiringSecureCoding: false) {
            return data.base64EncodedString()
        }
        return String(describing: value)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter FileMetadataReaderTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/CleanStorageCore/DatalessDetector.swift Sources/CleanStorageCore/FileMetadataReader.swift Sources/CleanStorageCore/ScanCancellation.swift Tests/CleanStorageCoreTests/FileMetadataReaderTests.swift
git commit -m "$(cat <<'EOF'
Read file identity metadata and detect dataless placeholders.

EOF
)"
```

---

### Task 5: File enumeration

**Files:**
- Create: `Sources/CleanStorageCore/FileEnumerator.swift`
- Create: `Tests/CleanStorageCoreTests/FileEnumeratorTests.swift`

- [ ] **Step 1: Write the failing test**

Create `Tests/CleanStorageCoreTests/FileEnumeratorTests.swift`:

```swift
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

    func testFollowsSymlinkToFileOutsideRootAndDoesNotRecordSymlinkPath() throws {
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

        let result = try FileEnumerator().enumerate(path: root.path)
        XCTAssertEqual(result.files.map(\.path), [target.path])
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter FileEnumeratorTests`
Expected: FAIL with `FileEnumerator` not found.

- [ ] **Step 3: Write minimal implementation**

Create `Sources/CleanStorageCore/FileEnumerator.swift`:

```swift
import Foundation

public struct FileEnumerator: Sendable {
    private let datalessDetector: any DatalessDetecting
    private let cancellation: ScanCancellation

    public init(
        datalessDetector: any DatalessDetecting = SystemDatalessDetector(),
        cancellation: ScanCancellation = ScanCancellation()
    ) {
        self.datalessDetector = datalessDetector
        self.cancellation = cancellation
    }

    public func enumerate(path: String) throws -> EnumerationResult {
        try cancellation.throwIfCancelled()

        let root = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else {
            throw ScanFailure.pathNotFound(path)
        }

        var files: [FileRecord] = []
        var skipped: [SkippedItem] = []
        var dataless: [DatalessItem] = []
        var visitedDirectories: Set<String> = []
        var recordedFilePaths: Set<String> = []

        try walk(
            url: root,
            files: &files,
            skipped: &skipped,
            dataless: &dataless,
            visitedDirectories: &visitedDirectories,
            recordedFilePaths: &recordedFilePaths
        )

        files.sort { $0.path < $1.path }
        skipped.sort { $0.path < $1.path }
        dataless.sort { $0.path < $1.path }
        return EnumerationResult(files: files, skipped: skipped, dataless: dataless)
    }

    private func walk(
        url: URL,
        files: inout [FileRecord],
        skipped: inout [SkippedItem],
        dataless: inout [DatalessItem],
        visitedDirectories: inout Set<String>,
        recordedFilePaths: inout Set<String>
    ) throws {
        try cancellation.throwIfCancelled()

        let metadata: FileMetadata
        do {
            metadata = try FileMetadataReader.read(url: url)
        } catch {
            skipped.append(SkippedItem(path: url.path, reason: "unreadable"))
            return
        }

        if metadata.isSymbolicLink {
            let resolved = url.resolvingSymlinksInPath()
            if resolved.path == url.path || !FileManager.default.fileExists(atPath: resolved.path) {
                skipped.append(SkippedItem(path: url.path, reason: "brokenSymlink"))
                return
            }
            try walk(
                url: resolved,
                files: &files,
                skipped: &skipped,
                dataless: &dataless,
                visitedDirectories: &visitedDirectories,
                recordedFilePaths: &recordedFilePaths
            )
            return
        }

        if metadata.isDirectory {
            let identity = metadata.volumeIdentifier + "|" + metadata.fileResourceIdentifier
            if visitedDirectories.contains(identity) {
                return
            }
            visitedDirectories.insert(identity)

            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: Array(FileMetadataReader.resourceKeys),
                    options: []
                )
            } catch {
                skipped.append(SkippedItem(path: url.path, reason: "unreadable"))
                return
            }

            for child in children.sorted(by: { $0.path < $1.path }) {
                try walk(
                    url: child,
                    files: &files,
                    skipped: &skipped,
                    dataless: &dataless,
                    visitedDirectories: &visitedDirectories,
                    recordedFilePaths: &recordedFilePaths
                )
            }
            return
        }

        guard metadata.isRegularFile else {
            return
        }

        if recordedFilePaths.contains(metadata.path) {
            return
        }

        if datalessDetector.isDataless(url: url, values: metadata.resourceValues, bsdFlags: metadata.bsdFlags) {
            recordedFilePaths.insert(metadata.path)
            dataless.append(DatalessItem(path: metadata.path, logicalSize: metadata.logicalSize))
            return
        }

        if metadata.logicalSize == 0 {
            recordedFilePaths.insert(metadata.path)
            return
        }

        if !FileManager.default.isReadableFile(atPath: metadata.path) {
            skipped.append(SkippedItem(path: metadata.path, reason: "permissionDenied"))
            return
        }

        recordedFilePaths.insert(metadata.path)
        files.append(
            FileRecord(
                path: metadata.path,
                logicalSize: metadata.logicalSize,
                allocatedSize: metadata.allocatedSize,
                volumeIdentifier: metadata.volumeIdentifier,
                fileResourceIdentifier: metadata.fileResourceIdentifier,
                linkCount: metadata.linkCount,
                fileContentIdentifier: metadata.fileContentIdentifier
            )
        )
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter FileEnumeratorTests`
Expected: PASS. `testUnreadableFileIsSkipped` relies on `chmod 000` plus `FileManager.isReadableFile(atPath:)`.

- [ ] **Step 5: Commit**

```bash
git add Sources/CleanStorageCore/FileEnumerator.swift Tests/CleanStorageCoreTests/FileEnumeratorTests.swift
git commit -m "$(cat <<'EOF'
Enumerate files with symlink following, cycle protection, and skip lists.

EOF
)"
```

---

### Task 6: Three-stage duplicate finding

**Files:**
- Create: `Sources/CleanStorageCore/DuplicateFinder.swift`
- Create: `Tests/CleanStorageCoreTests/DuplicateFinderTests.swift`

- [ ] **Step 1: Write the failing test**

Create `Tests/CleanStorageCoreTests/DuplicateFinderTests.swift`:

```swift
import XCTest
@testable import CleanStorageCore

final class DuplicateFinderTests: XCTestCase {
    func testUniqueSizesAreNotHashedIntoGroups() throws {
        let files = [
            record(path: "/tmp/a", size: 3),
            record(path: "/tmp/b", size: 4)
        ]
        let finder = DuplicateFinder(hasher: FakeHasher(partial: [:], full: [:]))
        let result = try finder.findDuplicates(in: files)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertTrue(result.skipped.isEmpty)
    }

    func testSameContentFormsOneGroup() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.txt")
        let b = dir.appendingPathComponent("b.txt")
        try TestSupport.write(a, string: "repeat-me")
        try TestSupport.write(b, string: "repeat-me")

        let files = try FileEnumerator().enumerate(path: dir.path).files
        let result = try DuplicateFinder().findDuplicates(in: files)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(Set(result.groups[0].files.map(\.path)), [a.path, b.path])
        XCTAssertEqual(result.groups[0].logicalSize, 9)
    }

    func testSameSizeDifferentContentDoesNotGroup() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("a.txt"), string: "abcd")
        try TestSupport.write(dir.appendingPathComponent("b.txt"), string: "abce")

        let files = try FileEnumerator().enumerate(path: dir.path).files
        let result = try DuplicateFinder().findDuplicates(in: files)
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testUnreadableCandidateIsSkipped() throws {
        let files = [
            record(path: "/tmp/missing-a", size: 10),
            record(path: "/tmp/missing-b", size: 10)
        ]
        let result = try DuplicateFinder().findDuplicates(in: files)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertEqual(Set(result.skipped.map(\.path)), ["/tmp/missing-a", "/tmp/missing-b"])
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

private struct FakeHasher: FileHashing {
    var partial: [String: String]
    var full: [String: String]

    func partialDigest(path: String, logicalSize: Int64) throws -> String {
        if let value = partial[path] { return value }
        throw ScanFailure.invalidInput(path)
    }

    func fullDigest(path: String) throws -> String {
        if let value = full[path] { return value }
        throw ScanFailure.invalidInput(path)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter DuplicateFinderTests`
Expected: FAIL with `DuplicateFinder` not found.

- [ ] **Step 3: Write minimal implementation**

Add this protocol to `Sources/CleanStorageCore/FileHasher.swift`:

```swift
public protocol FileHashing: Sendable {
    func partialDigest(path: String, logicalSize: Int64) throws -> String
    func fullDigest(path: String) throws -> String
}

public struct LiveFileHasher: FileHashing {
    public init() {}

    public func partialDigest(path: String, logicalSize: Int64) throws -> String {
        try FileHasher.partialDigest(path: path, logicalSize: logicalSize)
    }

    public func fullDigest(path: String) throws -> String {
        try FileHasher.fullDigest(path: path)
    }
}
```

Create `Sources/CleanStorageCore/DuplicateFinder.swift`:

```swift
import Foundation

public struct DuplicateFinder: Sendable {
    private let hasher: any FileHashing
    private let cancellation: ScanCancellation

    public init(
        hasher: any FileHashing = LiveFileHasher(),
        cancellation: ScanCancellation = ScanCancellation()
    ) {
        self.hasher = hasher
        self.cancellation = cancellation
    }

    public func findDuplicates(in files: [FileRecord]) throws -> (groups: [DuplicateGroup], skipped: [SkippedItem]) {
        var skipped: [SkippedItem] = []
        let sizeCandidates = Dictionary(grouping: files, by: \.logicalSize)
            .values
            .filter { $0.count >= 2 }
            .flatMap { $0 }

        var partialBuckets: [String: [FileRecord]] = [:]
        var fullDigestByPath: [String: String] = [:]

        for file in sizeCandidates {
            try cancellation.throwIfCancelled()
            do {
                let digest = try hasher.partialDigest(path: file.path, logicalSize: file.logicalSize)
                if file.logicalSize <= Int64(FileHasher.chunkSize * 2) {
                    fullDigestByPath[file.path] = digest
                }
                partialBuckets[ "\(file.logicalSize)|\(digest)", default: []].append(file)
            } catch {
                skipped.append(SkippedItem(path: file.path, reason: "hashFailed"))
            }
        }

        var fullBuckets: [String: [FileRecord]] = [:]
        for bucket in partialBuckets.values where bucket.count >= 2 {
            for file in bucket {
                try cancellation.throwIfCancelled()
                do {
                    let digest: String
                    if let existing = fullDigestByPath[file.path] {
                        digest = existing
                    } else {
                        digest = try hasher.fullDigest(path: file.path)
                    }
                    fullBuckets[digest, default: []].append(file)
                } catch {
                    skipped.append(SkippedItem(path: file.path, reason: "hashFailed"))
                }
            }
        }

        let groups = fullBuckets.compactMap { digest, bucket -> DuplicateGroup? in
            guard bucket.count >= 2 else { return nil }
            let files = bucket
                .map { DuplicateFile(path: $0.path, logicalSize: $0.logicalSize, allocatedSize: $0.allocatedSize) }
                .sorted { $0.path < $1.path }
            return DuplicateGroup(
                sha256: digest,
                logicalSize: files[0].logicalSize,
                reclaimableBytes: 0,
                files: files,
                cloneDetectionUnavailable: bucket.contains { !$0.cloneDetectionAvailable }
            )
        }
        .sorted { $0.sha256 < $1.sha256 }

        skipped.sort { $0.path < $1.path }
        return (groups, skipped)
    }
}
```

Keep a private map from path to `FileRecord` if later accounting needs identity. Task 7 will look up original `FileRecord`s by path from the enumeration list, so `DuplicateGroup` does not need identity fields.

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter DuplicateFinderTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/CleanStorageCore/FileHasher.swift Sources/CleanStorageCore/DuplicateFinder.swift Tests/CleanStorageCoreTests/DuplicateFinderTests.swift
git commit -m "$(cat <<'EOF'
Group exact duplicates with size, partial hash, then full SHA256.

EOF
)"
```

---

### Task 7: Reclaimable space accounting

**Files:**
- Create: `Sources/CleanStorageCore/SpaceAccountant.swift`
- Create: `Tests/CleanStorageCoreTests/SpaceAccountantTests.swift`

- [ ] **Step 1: Write the failing test**

Create `Tests/CleanStorageCoreTests/SpaceAccountantTests.swift`:

```swift
import XCTest
@testable import CleanStorageCore

final class SpaceAccountantTests: XCTestCase {
    func testIndependentCopiesCountExtraAllocatedBytes() {
        let records = [
            record(path: "/b", fileID: "2", contentID: 20, allocated: 4096),
            record(path: "/a", fileID: "1", contentID: 10, allocated: 4096)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/a", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/b", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 4096)
        XCTAssertEqual(accounted[0].files.map(\.path), ["/a", "/b"])
    }

    func testHardLinksReclaimZero() {
        let records = [
            record(path: "/a", fileID: "1", contentID: 10, allocated: 4096),
            record(path: "/b", fileID: "1", contentID: 10, allocated: 4096)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/a", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/b", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 0)
    }

    func testClonesReclaimZero() {
        let records = [
            record(path: "/a", fileID: "1", contentID: 99, allocated: 8192),
            record(path: "/b", fileID: "2", contentID: 99, allocated: 8192)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 8,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/a", logicalSize: 8, allocatedSize: 8192),
                DuplicateFile(path: "/b", logicalSize: 8, allocatedSize: 8192)
            ],
            cloneDetectionUnavailable: false
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 0)
    }

    func testMissingCloneIDTreatsFilesAsIndependentAndFlagsGroup() {
        let records = [
            record(path: "/a", fileID: "1", contentID: nil, allocated: 4096),
            record(path: "/b", fileID: "2", contentID: nil, allocated: 4096)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/a", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/b", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: true
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 4096)
        XCTAssertTrue(accounted[0].cloneDetectionUnavailable)
    }

    private func record(path: String, fileID: String, contentID: Int64?, allocated: Int64) -> FileRecord {
        FileRecord(
            path: path,
            logicalSize: 4,
            allocatedSize: allocated,
            volumeIdentifier: "vol",
            fileResourceIdentifier: fileID,
            linkCount: 1,
            fileContentIdentifier: contentID
        )
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter SpaceAccountantTests`
Expected: FAIL with `SpaceAccountant` not found.

- [ ] **Step 3: Write minimal implementation**

Create `Sources/CleanStorageCore/SpaceAccountant.swift`:

```swift
import Foundation

public enum SpaceAccountant {
    public static func apply(groups: [DuplicateGroup], records: [FileRecord]) -> [DuplicateGroup] {
        let recordsByPath = Dictionary(uniqueKeysWithValues: records.map { ($0.path, $0) })

        return groups.map { group in
            var group = group
            let sortedFiles = group.files.sorted { $0.path < $1.path }
            group.files = sortedFiles

            var objects: [String: Int64] = [:]
            var orderedKeys: [String] = []

            for file in sortedFiles {
                guard let record = recordsByPath[file.path] else { continue }
                let key = storageKey(for: record)
                if objects[key] == nil {
                    objects[key] = record.allocatedSize
                    orderedKeys.append(key)
                }
            }

            let kept = orderedKeys.first
            let reclaimable = orderedKeys
                .filter { $0 != kept }
                .reduce(Int64(0)) { $0 + (objects[$1] ?? 0) }
            group.reclaimableBytes = reclaimable
            return group
        }
    }

    static func storageKey(for record: FileRecord) -> String {
        if let contentID = record.fileContentIdentifier {
            return "clone|\(record.volumeIdentifier)|\(contentID)"
        }
        return "file|\(record.volumeIdentifier)|\(record.fileResourceIdentifier)"
    }
}
```

The keep rule uses the first file after path sort, then keeps that file's storage object. Extra paths of the same object add nothing.

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter SpaceAccountantTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/CleanStorageCore/SpaceAccountant.swift Tests/CleanStorageCoreTests/SpaceAccountantTests.swift
git commit -m "$(cat <<'EOF'
Count reclaimable bytes by independent storage objects.

EOF
)"
```

---

### Task 8: Scan engine orchestration

**Files:**
- Create: `Sources/CleanStorageCore/ScanEngine.swift`
- Create: `Tests/CleanStorageCoreTests/ScanEngineTests.swift`

- [ ] **Step 1: Write the failing test**

Create `Tests/CleanStorageCoreTests/ScanEngineTests.swift`:

```swift
import XCTest
@testable import CleanStorageCore

final class ScanEngineTests: XCTestCase {
    func testFindsIndependentDuplicatesAndReclaimableSpace() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("a.txt"), string: "duplicate-body")
        try TestSupport.write(dir.appendingPathComponent("b.txt"), string: "duplicate-body")
        try TestSupport.write(dir.appendingPathComponent("c.txt"), string: "unique")

        let result = try ScanEngine().scan(path: dir.path)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.scannedFileCount, 3)
        XCTAssertGreaterThan(result.reclaimableBytes, 0)
        XCTAssertEqual(result.groups[0].files.count, 2)
    }

    func testHardLinksStayGroupedWithZeroReclaimableBytes() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("original.txt")
        let linked = dir.appendingPathComponent("linked.txt")
        try TestSupport.write(original, string: "linked-body")
        try FileManager.default.linkItem(at: original, to: linked)

        let result = try ScanEngine().scan(path: dir.path)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups[0].files.count, 2)
        XCTAssertEqual(result.reclaimableBytes, 0)
    }

    func testCloneCopyDoesNotDoubleCountWhenIdentifiersMatch() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("original.bin")
        let copy = dir.appendingPathComponent("copy.bin")
        try TestSupport.write(original, data: Data(repeating: 0x5A, count: 128_000))
        try FileManager.default.copyItem(at: original, to: copy)

        let records = try FileEnumerator().enumerate(path: dir.path).files
        let result = try ScanEngine().scan(path: dir.path)
        XCTAssertEqual(result.groups.count, 1)

        let ids = Set(records.compactMap(\.fileContentIdentifier))
        if ids.count == 1 {
            XCTAssertEqual(result.reclaimableBytes, 0)
        } else {
            XCTAssertGreaterThan(result.reclaimableBytes, 0)
        }
    }

    func testDatalessFilesAreReportedAndNotGrouped() throws {
        struct CloudDetector: DatalessDetecting {
            func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool {
                url.lastPathComponent.hasPrefix("cloud-")
            }
        }

        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("cloud-a.txt"), string: "same")
        try TestSupport.write(dir.appendingPathComponent("cloud-b.txt"), string: "same")

        let result = try ScanEngine(datalessDetector: CloudDetector()).scan(path: dir.path)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertEqual(result.dataless.count, 2)
        XCTAssertEqual(result.scannedFileCount, 0)
    }

    func testCancellationThrowsInterrupted() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("a.txt"), string: "abc")

        let cancellation = ScanCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ScanEngine(cancellation: cancellation).scan(path: dir.path)) { error in
            XCTAssertEqual(error as? ScanFailure, .interrupted)
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter ScanEngineTests`
Expected: FAIL with `ScanEngine` not found.

- [ ] **Step 3: Write minimal implementation**

Create `Sources/CleanStorageCore/ScanEngine.swift`:

```swift
import Foundation

public struct ScanEngine: Sendable {
    private let datalessDetector: any DatalessDetecting
    private let cancellation: ScanCancellation

    public init(
        datalessDetector: any DatalessDetecting = SystemDatalessDetector(),
        cancellation: ScanCancellation = ScanCancellation()
    ) {
        self.datalessDetector = datalessDetector
        self.cancellation = cancellation
    }

    public func scan(path: String) throws -> ScanResult {
        try cancellation.throwIfCancelled()

        let enumeration = try FileEnumerator(
            datalessDetector: datalessDetector,
            cancellation: cancellation
        ).enumerate(path: path)

        let duplicates = try DuplicateFinder(
            cancellation: cancellation
        ).findDuplicates(in: enumeration.files)

        let groups = SpaceAccountant.apply(groups: duplicates.groups, records: enumeration.files)
        let skipped = (enumeration.skipped + duplicates.skipped).sorted { $0.path < $1.path }
        let reclaimable = groups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }

        return ScanResult(
            groups: groups,
            skipped: skipped,
            dataless: enumeration.dataless,
            reclaimableBytes: reclaimable,
            scannedFileCount: enumeration.files.count
        )
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter ScanEngineTests`
Expected: PASS

Then run: `swift test`
Expected: PASS for the whole package.

- [ ] **Step 5: Commit**

```bash
git add Sources/CleanStorageCore/ScanEngine.swift Tests/CleanStorageCoreTests/ScanEngineTests.swift
git commit -m "$(cat <<'EOF'
Scan a path and return duplicate groups with reclaimable space.

EOF
)"
```

---

### Task 9: Command-line interface

**Files:**
- Modify: `Sources/cleanstorage/CleanStorageCLI.swift`
- Modify: `README.md`

- [ ] **Step 1: Write the failing CLI check**

Run:

```bash
swift run cleanstorage scan /tmp
```

Expected: FAIL or exit 1 with `cleanstorage scaffold`, because the CLI is still a stub.

- [ ] **Step 2: Implement the CLI**

Replace `Sources/cleanstorage/CleanStorageCLI.swift` with:

```swift
import CleanStorageCore
import Darwin
import Foundation

@main
enum CleanStorageCLI {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.first == "scan", arguments.count >= 2 else {
            writeError("usage: cleanstorage scan <path> [--json]\n")
            exit(1)
        }

        let path = arguments[1]
        let extras = Array(arguments.dropFirst(2))
        let wantsJSON = extras.contains("--json")
        if extras.contains(where: { $0 != "--json" }) {
            writeError("usage: cleanstorage scan <path> [--json]\n")
            exit(1)
        }

        let cancellation = ScanCancellation()
        let signalSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: DispatchQueue.global())
        signal(SIGINT, SIG_IGN)
        signalSource.setEventHandler {
            cancellation.cancel()
        }
        signalSource.resume()

        do {
            let result = try ScanEngine(cancellation: cancellation).scan(path: path)
            if cancellation.isCancelled {
                exit(2)
            }
            let output = wantsJSON ? try ScanReport.json(result) : ScanReport.text(result)
            print(output)
            exit(0)
        } catch ScanFailure.pathNotFound(let missing) {
            writeError("path not found: \(missing)\n")
            exit(1)
        } catch ScanFailure.invalidInput(let message) {
            writeError("\(message)\n")
            exit(1)
        } catch ScanFailure.interrupted {
            exit(2)
        } catch {
            writeError("scan failed: \(error)\n")
            exit(1)
        }
    }

    private static func writeError(_ message: String) {
        FileHandle.standardError.write(Data(message.utf8))
    }
}
```

- [ ] **Step 3: Verify CLI success, JSON, and missing path**

Create a temp fixture and run:

```bash
FIXTURE=$(mktemp -d)
printf 'same' > "$FIXTURE/a.txt"
printf 'same' > "$FIXTURE/b.txt"
swift run cleanstorage scan "$FIXTURE"
swift run cleanstorage scan "$FIXTURE" --json
swift run cleanstorage scan "$FIXTURE/missing"
echo $?
```

Expected:

- First command prints `groups: 1` and both file paths, exit 0
- Second command prints JSON containing `"reclaimableBytes"` and both paths, exit 0
- Third command prints `path not found:` and the last `echo $?` is `1`

- [ ] **Step 4: Run the full test suite**

Run: `swift test`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/cleanstorage/CleanStorageCLI.swift README.md
git commit -m "$(cat <<'EOF'
Add the cleanstorage scan CLI with text and JSON output.

EOF
)"
```

---

## Spec Coverage

| Spec requirement | Task |
|---|---|
| Swift Package + `cleanstorage scan` | 1, 9 |
| Text and `--json` | 2, 9 |
| In-memory enumeration and metadata keys | 4, 5 |
| Follow symlinks, cycle guard, record real files only | 5 |
| Hidden files, packages as directories, skip empty files | 5 |
| Dataless files listed, not hashed | 4, 5, 8 |
| Size → partial hash → full SHA256 | 3, 6 |
| Hard links and clones grouped, space not doubled | 7, 8 |
| `cloneDetectionUnavailable` fallback | 6, 7 |
| Skip unreadable files, continue scan | 5, 6 |
| Missing path exit 1, interrupt exit 2 | 8, 9 |
| Temp-directory tests listed in the spec | 3, 5, 6, 7, 8 |

## Self-review notes

- No TBD/TODO placeholders remain in task steps.
- `ScanEngine.scan(path:)` is the only engine entry; cancellation is injected at init.
- `DuplicateFinder.findDuplicates(in:)` returns groups with `reclaimableBytes = 0`; `SpaceAccountant.apply` fills the real value.
- `scannedFileCount` is `enumeration.files.count`, which already excludes empty, dataless, and skipped files.
