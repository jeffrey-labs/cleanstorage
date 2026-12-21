import CleanStorageCore
import Foundation
import Observation

public enum SessionPhase: Equatable, Sendable {
    case idle
    case scanning
    case results
    case confirmingTrash
    case moving
    case finished
}

public enum FileRole: Equatable, Sendable {
    case keep
    case trash
    case skipped
    case unknown
}

@MainActor
@Observable
public final class CleanStorageSession {
    public private(set) var selectedPath: String?
    public private(set) var phase: SessionPhase = .idle
    public private(set) var snapshot: ScanSnapshot?
    public private(set) var plan: TrashPlan?
    public private(set) var applyResult: TrashApplyResult?
    public private(set) var errorMessage: String?
    public private(set) var scanProgress: ScanProgress?
    public private(set) var contentSummary: [FileKindSummary] = []
    public private(set) var selectedFilePath: String?
    public private(set) var selectedFileAnalysis: FileContentAnalysis?
    public private(set) var selectedTrashPaths: Set<String> = []

    private let scanner: any DuplicateScanning
    private let trasher: any DuplicateTrashing
    private var cancellation: ScanCancellation?
    private var baselinePlan: TrashPlan?

    public init(
        scanner: any DuplicateScanning = LiveDuplicateScanner(),
        trasher: any DuplicateTrashing = LiveDuplicateTrasher()
    ) {
        self.scanner = scanner
        self.trasher = trasher
    }

    public var canScan: Bool {
        selectedPath != nil && phase != .scanning && phase != .moving
    }

    public var canTrash: Bool {
        phase == .results && !(plan?.pending.isEmpty ?? true)
    }

    public var resultFiles: [FileRecord] {
        (snapshot?.records ?? []).sorted { $0.path < $1.path }
    }

    public var isBusy: Bool {
        phase == .scanning || phase == .moving
    }

    public func selectPath(_ path: String) {
        selectedPath = path
        snapshot = nil
        plan = nil
        applyResult = nil
        errorMessage = nil
        scanProgress = nil
        contentSummary = []
        selectedFilePath = nil
        selectedFileAnalysis = nil
        resetTrashSelection()
        phase = .idle
    }

    public func scan() async {
        guard let path = selectedPath, phase != .scanning, phase != .moving else {
            return
        }

        errorMessage = nil
        applyResult = nil
        snapshot = nil
        plan = nil
        contentSummary = []
        selectedFilePath = nil
        selectedFileAnalysis = nil
        resetTrashSelection()
        scanProgress = ScanProgress(
            stage: .enumerating,
            processedCount: 0,
            totalCount: 0,
            discoveredFileCount: 0,
            currentPath: path
        )
        phase = .scanning

        let cancellation = ScanCancellation()
        self.cancellation = cancellation
        let scanner = self.scanner
        let relay = ScanProgressRelay { [weak self] progress in
            guard let self, self.phase == .scanning else { return }
            self.scanProgress = progress
        }

        do {
            let snapshot = try await Task.detached(priority: .userInitiated) {
                try scanner.scan(path: path, cancellation: cancellation) { progress in
                    relay.publish(progress)
                }
            }.value

            if cancellation.isCancelled {
                finishCancelledScan()
                return
            }

            self.snapshot = snapshot
            let planned = TrashPlanner.plan(groups: snapshot.result.groups, records: snapshot.records)
            self.baselinePlan = planned
            self.selectedTrashPaths = Set(planned.pending.map(\.path))
            self.plan = planned
            self.contentSummary = FileContentAnalyzer.summarize(records: snapshot.records)
            self.scanProgress = nil
            phase = .results
        } catch ScanFailure.interrupted {
            finishCancelledScan()
        } catch {
            snapshot = nil
            plan = nil
            contentSummary = []
            scanProgress = nil
            resetTrashSelection()
            phase = .idle
            errorMessage = DisplayText.scanError(error)
        }

        self.cancellation = nil
    }

    public func selectFile(_ path: String?) {
        selectedFilePath = path
        if let path {
            selectedFileAnalysis = FileContentAnalyzer.analyze(path: path)
        } else {
            selectedFileAnalysis = nil
        }
    }

    public func cancelScan() {
        cancellation?.cancel()
    }

    public func clearError() {
        errorMessage = nil
    }

    public func beginTrashPreview() {
        guard phase == .results || phase == .finished else {
            return
        }
        guard let plan, !plan.pending.isEmpty else {
            errorMessage = "没有需要移到废纸篓的重复文件"
            return
        }
        errorMessage = nil
        phase = .confirmingTrash
    }

    public func cancelTrashPreview() {
        guard phase == .confirmingTrash else {
            return
        }
        phase = snapshot == nil ? .idle : .results
    }

    public func confirmTrash() async {
        guard phase == .confirmingTrash, let plan else {
            return
        }

        phase = .moving
        errorMessage = nil
        let cancellation = ScanCancellation()
        self.cancellation = cancellation
        let trasher = self.trasher

        let result = await Task.detached(priority: .userInitiated) {
            trasher.apply(plan, cancellation: cancellation)
        }.value

        applyResult = result
        phase = .finished
        self.cancellation = nil
        await rescanPreservingApplyResult()
    }

    public func isSelectedForTrash(_ path: String) -> Bool {
        selectedTrashPaths.contains(path)
    }

    public func canSelectForTrash(_ path: String) -> Bool {
        if selectedTrashPaths.contains(path) {
            return true
        }
        return canAddTrashSelection(path)
    }

    public func setTrashSelection(_ path: String, selected: Bool) {
        guard phase == .results || phase == .finished else {
            return
        }

        if selected {
            guard canAddTrashSelection(path) else {
                return
            }
            selectedTrashPaths.insert(path)
        } else {
            selectedTrashPaths.remove(path)
        }
        rebuildPlanFromSelection()
    }

    public func role(for path: String) -> FileRole {
        if plan?.kept.contains(where: { $0.path == path }) == true {
            return .keep
        }
        if plan?.pending.contains(where: { $0.path == path }) == true {
            return .trash
        }
        if plan?.skipped.contains(where: { $0.path == path }) == true {
            return .skipped
        }
        if snapshot?.result.skipped.contains(where: { $0.path == path }) == true {
            return .skipped
        }
        return .unknown
    }

    private func rescanPreservingApplyResult() async {
        let keptResult = applyResult
        await scan()
        applyResult = keptResult
        if snapshot != nil {
            phase = .results
        }
    }

    private func finishCancelledScan() {
        snapshot = nil
        plan = nil
        contentSummary = []
        selectedFilePath = nil
        selectedFileAnalysis = nil
        scanProgress = nil
        resetTrashSelection()
        phase = .idle
        errorMessage = "扫描已取消"
    }

    private func resetTrashSelection() {
        selectedTrashPaths = []
        baselinePlan = nil
    }

    private func canAddTrashSelection(_ path: String) -> Bool {
        guard snapshot != nil else {
            return false
        }
        guard duplicatePaths.contains(path) else {
            return false
        }
        guard !isSkippedFromTrash(path) else {
            return false
        }
        guard !PathGuard.isProtected(path) else {
            return false
        }

        var proposed = selectedTrashPaths
        proposed.insert(path)
        return groupsKeepingACopy(selected: proposed)
    }

    private func groupsKeepingACopy(selected: Set<String>) -> Bool {
        guard let groups = snapshot?.result.groups else {
            return false
        }
        for group in groups {
            let remaining = group.files.contains { file in
                !selected.contains(file.path) && !isSkippedFromTrash(file.path)
            }
            if !remaining {
                return false
            }
        }
        return true
    }

    private func rebuildPlanFromSelection() {
        guard let snapshot, let baselinePlan else {
            return
        }

        let recordsByPath = Dictionary(uniqueKeysWithValues: snapshot.records.map { ($0.path, $0) })
        var kept: [TrashItem] = []
        var pending: [TrashItem] = []
        var reclaimableBytes: Int64 = 0
        var keptKeys: Set<String> = []
        var pendingKeys: Set<String> = []

        for path in duplicatePaths.sorted() {
            guard let record = recordsByPath[path] else {
                continue
            }
            if isSkippedFromTrash(path) {
                continue
            }
            let item = trashItem(from: record)
            if selectedTrashPaths.contains(path) {
                pending.append(item)
            } else {
                kept.append(item)
                keptKeys.insert(SpaceAccountant.storageKey(for: record))
            }
        }

        for item in pending {
            guard let record = recordsByPath[item.path] else {
                continue
            }
            let key = SpaceAccountant.storageKey(for: record)
            if !keptKeys.contains(key), pendingKeys.insert(key).inserted {
                reclaimableBytes += record.allocatedSize
            }
        }

        plan = TrashPlan(
            kept: kept,
            pending: pending,
            skipped: baselinePlan.skipped,
            reclaimableBytes: reclaimableBytes
        )
    }

    private var duplicatePaths: Set<String> {
        Set((snapshot?.result.groups ?? []).flatMap { $0.files.map(\.path) })
    }

    private func isSkippedFromTrash(_ path: String) -> Bool {
        if PathGuard.isProtected(path) {
            return true
        }
        if baselinePlan?.skipped.contains(where: { $0.path == path }) == true {
            return true
        }
        if snapshot?.result.skipped.contains(where: { $0.path == path }) == true {
            return true
        }
        return false
    }

    private func trashItem(from record: FileRecord) -> TrashItem {
        TrashItem(
            path: record.path,
            logicalSize: record.logicalSize,
            allocatedSize: record.allocatedSize,
            volumeIdentifier: record.volumeIdentifier,
            fileResourceIdentifier: record.fileResourceIdentifier,
            fileContentIdentifier: record.fileContentIdentifier
        )
    }
}

private final class ScanProgressRelay: @unchecked Sendable {
    private let handler: @MainActor (ScanProgress) -> Void

    init(handler: @escaping @MainActor (ScanProgress) -> Void) {
        self.handler = handler
    }

    func publish(_ progress: ScanProgress) {
        Task { @MainActor in
            handler(progress)
        }
    }
}
