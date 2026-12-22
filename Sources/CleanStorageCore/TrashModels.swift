import Foundation

public struct TrashItem: Equatable, Codable, Sendable {
    public var path: String
    public var logicalSize: Int64
    public var allocatedSize: Int64
    public var volumeIdentifier: String
    public var fileResourceIdentifier: String
    public var fileContentIdentifier: Int64?
    public var sha256: String?

    public init(
        path: String,
        logicalSize: Int64,
        allocatedSize: Int64,
        volumeIdentifier: String = "",
        fileResourceIdentifier: String = "",
        fileContentIdentifier: Int64? = nil,
        sha256: String? = nil
    ) {
        self.path = path
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.volumeIdentifier = volumeIdentifier
        self.fileResourceIdentifier = fileResourceIdentifier
        self.fileContentIdentifier = fileContentIdentifier
        self.sha256 = sha256
    }
}

public struct TrashPlan: Equatable, Sendable {
    public var kept: [TrashItem]
    public var pending: [TrashItem]
    public var skipped: [SkippedItem]
    public var reclaimableBytes: Int64

    public init(
        kept: [TrashItem],
        pending: [TrashItem],
        skipped: [SkippedItem],
        reclaimableBytes: Int64
    ) {
        self.kept = kept
        self.pending = pending
        self.skipped = skipped
        self.reclaimableBytes = reclaimableBytes
    }
}

public enum RemovalMode: String, Equatable, Codable, Sendable {
    case trash
    case permanentDelete
}

public struct TrashApplyResult: Equatable, Sendable {
    public var moved: [TrashItem]
    public var failed: [SkippedItem]
    public var mode: RemovalMode

    public init(moved: [TrashItem], failed: [SkippedItem], mode: RemovalMode = .trash) {
        self.moved = moved
        self.failed = failed
        self.mode = mode
    }
}
