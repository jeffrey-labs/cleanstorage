import CleanStorageCore
import Foundation

public protocol DuplicateScanning: Sendable {
    func scan(path: String, cancellation: ScanCancellation) throws -> ScanSnapshot
    func scan(
        path: String,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot
    func scan(
        path: String,
        includedKinds: Set<FileKind>?,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot
}

public protocol DuplicateTrashing: Sendable {
    func apply(_ plan: TrashPlan, cancellation: ScanCancellation) -> TrashApplyResult
    func apply(_ plan: TrashPlan, mode: RemovalMode, cancellation: ScanCancellation) -> TrashApplyResult
}

extension DuplicateTrashing {
    public func apply(_ plan: TrashPlan, mode: RemovalMode, cancellation: ScanCancellation) -> TrashApplyResult {
        let result = apply(plan, cancellation: cancellation)
        return TrashApplyResult(moved: result.moved, failed: result.failed, mode: mode)
    }
}

extension DuplicateScanning {
    public func scan(
        path: String,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot {
        try scan(path: path, cancellation: cancellation)
    }

    public func scan(
        path: String,
        includedKinds: Set<FileKind>?,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot {
        try scan(path: path, cancellation: cancellation, progress: progress)
    }
}

public struct LiveDuplicateScanner: DuplicateScanning {
    public init() {}

    public func scan(path: String, cancellation: ScanCancellation) throws -> ScanSnapshot {
        try scan(path: path, includedKinds: nil, cancellation: cancellation, progress: nil)
    }

    public func scan(
        path: String,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot {
        try scan(path: path, includedKinds: nil, cancellation: cancellation, progress: progress)
    }

    public func scan(
        path: String,
        includedKinds: Set<FileKind>?,
        cancellation: ScanCancellation,
        progress: ScanProgressHandler?
    ) throws -> ScanSnapshot {
        try ScanEngine(cancellation: cancellation).scanWithRecords(
            path: path,
            includedKinds: includedKinds,
            progress: progress
        )
    }
}

public struct LiveDuplicateTrasher: DuplicateTrashing {
    public init() {}

    public func apply(_ plan: TrashPlan, cancellation: ScanCancellation) -> TrashApplyResult {
        TrashMover(mode: .trash, cancellation: cancellation).apply(plan)
    }

    public func apply(_ plan: TrashPlan, mode: RemovalMode, cancellation: ScanCancellation) -> TrashApplyResult {
        TrashMover(mode: mode, cancellation: cancellation).apply(plan)
    }
}
