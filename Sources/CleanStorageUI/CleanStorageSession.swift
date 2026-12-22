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
    public private(set) var selectedScanKinds: Set<FileKind> = Set(FileKind.allCases)
    public private(set) var activeResultKindFilter: FileKind?

    private let scanner: any DuplicateScanning
    private let trasher: any DuplicateTrashing
    private var cancellation: ScanCancellation?
    private var baselinePlan: TrashPlan?
    private var cachedResultFiles: [FileRecord] = []
    private var recordsByPath: [String: FileRecord] = [:]
    private var fileKindsByPath: [String: FileKind] = [:]
    private var digestByPathCache: [String: String] = [:]
    private var scannedLinkCounts: [String: Int] = [:]
    private var duplicatePathSet: Set<String> = []
    private var skippedPathSet: Set<String> = []
    private var roleByPath: [String: FileRole] = [:]
    private var analysisGeneration = 0

    public init(
        scanner: any DuplicateScanning = LiveDuplicateScanner(),
        trasher: any DuplicateTrashing = LiveDuplicateTrasher()
    ) {
        self.scanner = scanner
        self.trasher = trasher
    }

    public var canScan: Bool {
        selectedPath != nil && !selectedScanKinds.isEmpty && phase != .scanning && phase != .moving
    }

    public var isAllScanKindsSelected: Bool {
        selectedScanKinds.count == FileKind.allCases.count
    }

    public var isMediaScanKindsSelected: Bool {
        selectedScanKinds == FileKind.mediaKinds
    }

    public var canTrash: Bool {
        phase == .results && !(plan?.pending.isEmpty ?? true)
    }

    public var resultFiles: [FileRecord] {
        cachedResultFiles
    }

    public var filteredResultFiles: [FileRecord] {
        guard let filter = activeResultKindFilter else {
            return cachedResultFiles
        }
        return cachedResultFiles.filter { fileKind(for: $0.path) == filter }
    }

    public func fileKind(for path: String) -> FileKind {
        fileKindsByPath[path] ?? FileContentAnalyzer.kind(for: path)
    }

    public func isScanKindSelected(_ kind: FileKind) -> Bool {
        selectedScanKinds.contains(kind)
    }

    public func setScanKind(_ kind: FileKind, selected: Bool) {
        guard !isBusy else { return }
        if selected {
            selectedScanKinds.insert(kind)
        } else {
            selectedScanKinds.remove(kind)
        }
    }

    public func toggleScanKind(_ kind: FileKind) {
        setScanKind(kind, selected: !selectedScanKinds.contains(kind))
    }

    public func selectAllScanKinds() {
        guard !isBusy else { return }
        selectedScanKinds = Set(FileKind.allCases)
    }

    public func selectOnlyScanKinds(_ kinds: Set<FileKind>) {
        guard !isBusy else { return }
        selectedScanKinds = kinds
    }

    public func setResultKindFilter(_ kind: FileKind?) {
        activeResultKindFilter = kind
    }

    public var duplicateFileCount: Int {
        duplicatePathSet.count
    }

    public var selectedReclaimableBytes: Int64 {
        plan?.reclaimableBytes ?? 0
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
        activeResultKindFilter = nil
        clearResultCaches()
        resetTrashSelection()
        phase = .idle
    }

    public func scan() async {
        guard let path = selectedPath, !selectedScanKinds.isEmpty, phase != .scanning, phase != .moving else {
            return
        }

        errorMessage = nil
        applyResult = nil
        snapshot = nil
        plan = nil
        contentSummary = []
        selectedFilePath = nil
        selectedFileAnalysis = nil
        activeResultKindFilter = nil
        clearResultCaches()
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
        let includedKinds: Set<FileKind>? = isAllScanKindsSelected ? nil : selectedScanKinds
        let relay = ScanProgressRelay { [weak self] progress in
            guard let self, self.phase == .scanning else { return }
            self.scanProgress = progress
        }

        do {
            let snapshot = try await Task.detached(priority: .userInitiated) {
                try scanner.scan(path: path, includedKinds: includedKinds, cancellation: cancellation) { progress in
                    relay.publish(progress)
                }
            }.value

            if cancellation.isCancelled {
                finishCancelledScan()
                return
            }

            self.snapshot = snapshot
            self.cachedResultFiles = snapshot.records.sorted { $0.path < $1.path }
            self.recordsByPath = Dictionary(uniqueKeysWithValues: snapshot.records.map { ($0.path, $0) })
            self.fileKindsByPath = Dictionary(
                uniqueKeysWithValues: snapshot.records.map { ($0.path, FileContentAnalyzer.kind(for: $0.path)) }
            )
            self.scannedLinkCounts = SpaceAccountant.scannedLinkCounts(for: snapshot.records)
            var digests: [String: String] = [:]
            var duplicates: Set<String> = []
            for group in snapshot.result.groups {
                for file in group.files {
                    digests[file.path] = group.sha256
                    duplicates.insert(file.path)
                }
            }
            self.digestByPathCache = digests
            self.duplicatePathSet = duplicates
            let planned = TrashPlanner.plan(groups: snapshot.result.groups, records: snapshot.records)
            self.baselinePlan = planned
            self.skippedPathSet = Set(
                snapshot.result.skipped.map(\.path) + planned.skipped.map(\.path)
            )
            self.selectedTrashPaths = Set(planned.pending.map(\.path))
            self.plan = planned
            rebuildRoleCache()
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
            activeResultKindFilter = nil
            clearResultCaches()
            resetTrashSelection()
            phase = .idle
            errorMessage = DisplayText.scanError(error)
        }

        self.cancellation = nil
    }

    public func selectFile(_ path: String?) {
        selectedFilePath = path
        analysisGeneration += 1
        let generation = analysisGeneration
        guard let path else {
            selectedFileAnalysis = nil
            return
        }

        selectedFileAnalysis = nil
        Task.detached(priority: .userInitiated) {
            let analysis = FileContentAnalyzer.analyze(path: path)
            await MainActor.run {
                guard self.analysisGeneration == generation, self.selectedFilePath == path else {
                    return
                }
                self.selectedFileAnalysis = analysis
            }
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
        roleByPath[path] ?? .unknown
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
        activeResultKindFilter = nil
        scanProgress = nil
        clearResultCaches()
        resetTrashSelection()
        phase = .idle
        errorMessage = "扫描已取消"
    }

    private func clearResultCaches() {
        cachedResultFiles = []
        recordsByPath = [:]
        fileKindsByPath = [:]
        digestByPathCache = [:]
        scannedLinkCounts = [:]
        duplicatePathSet = []
        skippedPathSet = []
        roleByPath = [:]
    }

    private func rebuildRoleCache() {
        var roles: [String: FileRole] = [:]
        if let snapshot {
            for item in snapshot.result.skipped {
                roles[item.path] = .skipped
            }
        }
        if let plan {
            for item in plan.skipped {
                roles[item.path] = .skipped
            }
            for item in plan.pending {
                roles[item.path] = .trash
            }
            for item in plan.kept {
                roles[item.path] = .keep
            }
        }
        roleByPath = roles
    }

    private func resetTrashSelection() {
        selectedTrashPaths = []
        baselinePlan = nil
    }

    private func canAddTrashSelection(_ path: String) -> Bool {
        guard snapshot != nil else {
            return false
        }
        guard duplicatePathSet.contains(path) else {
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
        guard let baselinePlan else {
            return
        }

        var kept: [TrashItem] = []
        var pending: [TrashItem] = []
        var reclaimableBytes: Int64 = 0
        var keptKeys: Set<String> = []
        var pendingKeys: Set<String> = []

        for path in duplicatePathSet.sorted() {
            guard let record = recordsByPath[path] else {
                continue
            }
            if isSkippedFromTrash(path) {
                continue
            }
            let item = trashItem(from: record, sha256: digestByPathCache[path])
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
                reclaimableBytes += SpaceAccountant.reclaimableSize(
                    for: record,
                    scannedLinkCounts: scannedLinkCounts
                )
            }
        }

        plan = TrashPlan(
            kept: kept,
            pending: pending,
            skipped: baselinePlan.skipped,
            reclaimableBytes: reclaimableBytes
        )
        rebuildRoleCache()
    }

    private func isSkippedFromTrash(_ path: String) -> Bool {
        if skippedPathSet.contains(path) {
            return true
        }
        return PathGuard.isProtected(path)
    }

    private func trashItem(from record: FileRecord, sha256: String?) -> TrashItem {
        TrashItem(
            path: record.path,
            logicalSize: record.logicalSize,
            allocatedSize: record.allocatedSize,
            volumeIdentifier: record.volumeIdentifier,
            fileResourceIdentifier: record.fileResourceIdentifier,
            fileContentIdentifier: record.fileContentIdentifier,
            sha256: sha256
        )
    }
}

private final class ScanProgressRelay: @unchecked Sendable {
    private let handler: @MainActor (ScanProgress) -> Void

    init(handler: @escaping @MainActor (ScanProgress) -> Void) {
        self.handler = handler
    }

    func publish(_ progress: ScanProgress) {
        lock.lock()
        latest = progress
        let shouldSchedule = !scheduled
        if shouldSchedule {
            scheduled = true
        }
        lock.unlock()

        guard shouldSchedule else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            let progress = self.takeLatest()
            if let progress {
                self.handler(progress)
            }
        }
    }

    private let lock = NSLock()
    private var latest: ScanProgress?
    private var scheduled = false

    private func takeLatest() -> ScanProgress? {
        lock.lock()
        defer { lock.unlock() }
        let progress = latest
        scheduled = false
        return progress
    }
}
