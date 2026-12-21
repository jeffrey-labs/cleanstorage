import CleanStorageCore
import Foundation

public protocol DuplicateScanning: Sendable {
    func scan(path: String, cancellation: ScanCancellation) throws -> ScanSnapshot
    func scan(
        path: String,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot
}

public protocol DuplicateTrashing: Sendable {
    func apply(_ plan: TrashPlan, cancellation: ScanCancellation) -> TrashApplyResult
}

extension DuplicateScanning {
    public func scan(
        path: String,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot {
        try scan(path: path, cancellation: cancellation)
    }
}

public struct LiveDuplicateScanner: DuplicateScanning {
    public init() {}

    public func scan(path: String, cancellation: ScanCancellation) throws -> ScanSnapshot {
        try scan(path: path, cancellation: cancellation, progress: nil)
    }

    public func scan(
        path: String,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot {
        try ScanEngine(cancellation: cancellation).scanWithRecords(path: path, progress: progress)
    }
}

public struct LiveDuplicateTrasher: DuplicateTrashing {
    public init() {}

    public func apply(_ plan: TrashPlan, cancellation: ScanCancellation) -> TrashApplyResult {
        TrashMover(cancellation: cancellation).apply(plan)
    }
}
