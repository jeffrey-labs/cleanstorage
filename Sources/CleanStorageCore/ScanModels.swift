import Foundation

public struct FileRecord: Equatable, Sendable {
    public var path: String
    public var logicalSize: Int64
    public var allocatedSize: Int64
    public var volumeIdentifier: String
    public var fileResourceIdentifier: String
    public var linkCount: Int
    public var fileContentIdentifier: Int64?
    public var kind: FileKind

    public init(
        path: String,
        logicalSize: Int64,
        allocatedSize: Int64,
        volumeIdentifier: String,
        fileResourceIdentifier: String,
        linkCount: Int,
        fileContentIdentifier: Int64?,
        kind: FileKind? = nil
    ) {
        self.path = path
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.volumeIdentifier = volumeIdentifier
        self.fileResourceIdentifier = fileResourceIdentifier
        self.linkCount = linkCount
        self.fileContentIdentifier = fileContentIdentifier
        self.kind = kind ?? FileContentAnalyzer.kind(for: path)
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
    public var kindSummary: [FileKindSummary]

    public init(
        groups: [DuplicateGroup],
        skipped: [SkippedItem],
        dataless: [DatalessItem],
        reclaimableBytes: Int64,
        scannedFileCount: Int,
        kindSummary: [FileKindSummary] = []
    ) {
        self.groups = groups
        self.skipped = skipped
        self.dataless = dataless
        self.reclaimableBytes = reclaimableBytes
        self.scannedFileCount = scannedFileCount
        self.kindSummary = kindSummary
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
