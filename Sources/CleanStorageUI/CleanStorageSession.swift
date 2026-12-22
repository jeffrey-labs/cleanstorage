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
    public private(set) var includedResultKinds: Set<FileKind> = Set(FileKind.allCases)
    public private(set) var showDuplicatesOnly: Bool = false
    public private(set) var pendingRemovalMode: RemovalMode = .trash

    public var activeResultKindFilter: FileKind? {
        includedResultKinds.count == 1 ? includedResultKinds.first : nil
    }

    private let scanner: any DuplicateScanning
    private let trasher: any DuplicateTrashing
    private let itemRemover: any ItemRemoving
    private var cancellation: ScanCancellation?
    private var baselinePlan: TrashPlan?
    private var cachedFilteredResultFiles: [FileRecord]?
    private var duplicateRecordsByPath: [String: FileRecord] = [:]
    private var digestByPathCache: [String: String] = [:]
    private var duplicateGroupNumberByPath: [String: Int] = [:]
    private var scannedLinkCounts: [String: Int] = [:]
    private var duplicatePathSet: Set<String> = []
    private var skippedPathSet: Set<String> = []
    private var roleByPath: [String: FileRole] = [:]
    private var analysisGeneration = 0

    public init(
        scanner: any DuplicateScanning = LiveDuplicateScanner(),
        trasher: any DuplicateTrashing = LiveDuplicateTrasher(),
        itemRemover: any ItemRemoving = LiveItemRemover()
    ) {
        self.scanner = scanner
        self.trasher = trasher
        self.itemRemover = itemRemover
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
        snapshot?.records ?? []
    }

    public var filteredResultFiles: [FileRecord] {
        if let cachedFilteredResultFiles {
            return cachedFilteredResultFiles
        }
        return resultFiles
    }

    public func isDuplicate(_ path: String) -> Bool {
        duplicatePathSet.contains(path)
    }

    public func duplicateGroupNumber(for path: String) -> Int? {
        duplicateGroupNumberByPath[path]
    }

    public func setShowDuplicatesOnly(_ value: Bool) {
        guard showDuplicatesOnly != value else { return }
        showDuplicatesOnly = value
        rebuildFilteredResultFiles()
    }

    public func selectAllDuplicateExtras() {
        guard let snapshot, phase == .results || phase == .finished else { return }
        selectedTrashPaths = defaultDuplicateTrashSelection(for: snapshot)
        rebuildPlanFromSelection()
    }

    public func clearTrashSelection() {
        guard phase == .results || phase == .finished else { return }
        selectedTrashPaths = []
        rebuildPlanFromSelection()
    }

    public var visibleSelectableTrashCount: Int {
        guard let snapshot else { return 0 }
        var total = 0
        for group in snapshot.result.groups {
            let eligible = group.files.filter { file in
                guard !isSkippedFromTrash(file.path) else { return false }
                let kind = duplicateRecordsByPath[file.path]?.kind ?? FileContentAnalyzer.kind(for: file.path)
                return includedResultKinds.contains(kind)
            }
            if eligible.count >= 2 {
                total += eligible.count - 1
            }
        }
        return total
    }

    public var visibleSelectedTrashCount: Int {
        if isAllResultKindsIncluded {
            return selectedTrashPaths.count
        }
        var count = 0
        for path in selectedTrashPaths {
            let kind = duplicateRecordsByPath[path]?.kind ?? FileContentAnalyzer.kind(for: path)
            if includedResultKinds.contains(kind) {
                count += 1
            }
        }
        return count
    }

    public var visibleDuplicateFileCount: Int {
        if isAllResultKindsIncluded {
            return duplicatePathSet.count
        }
        var count = 0
        for path in duplicatePathSet {
            let kind = duplicateRecordsByPath[path]?.kind ?? FileContentAnalyzer.kind(for: path)
            if includedResultKinds.contains(kind) {
                count += 1
            }
        }
        return count
    }

    public var visibleDuplicateGroupCount: Int {
        guard let snapshot else { return 0 }
        if isAllResultKindsIncluded {
            return snapshot.result.groups.count
        }
        var count = 0
        for group in snapshot.result.groups {
            let hasMatchingFile = group.files.contains { file in
                let kind = duplicateRecordsByPath[file.path]?.kind ?? FileContentAnalyzer.kind(for: file.path)
                return includedResultKinds.contains(kind)
            }
            if hasMatchingFile {
                count += 1
            }
        }
        return count
    }

    public func duplicateCount(for kind: FileKind) -> Int {
        var count = 0
        for path in duplicatePathSet {
            let fileKind = duplicateRecordsByPath[path]?.kind ?? FileContentAnalyzer.kind(for: path)
            if fileKind == kind {
                count += 1
            }
        }
        return count
    }

    public var isAllVisibleSelectableChecked: Bool {
        let selectable = visibleSelectableTrashCount
        return selectable > 0 && visibleSelectedTrashCount >= selectable
    }

    public func selectAllVisibleDuplicateExtras() {
        guard let snapshot, phase == .results || phase == .finished else { return }
        if isAllResultKindsIncluded {
            selectAllDuplicateExtras()
            return
        }

        var updated = selectedTrashPaths
        for group in snapshot.result.groups {
            let eligible = group.files
                .map(\.path)
                .sorted()
                .filter { path in
                    guard !isSkippedFromTrash(path) else { return false }
                    let kind = duplicateRecordsByPath[path]?.kind ?? FileContentAnalyzer.kind(for: path)
                    return includedResultKinds.contains(kind)
                }
            guard eligible.count >= 2 else { continue }
            for path in eligible {
                updated.remove(path)
            }
            for path in eligible.dropFirst() {
                updated.insert(path)
            }
        }
        selectedTrashPaths = updated
        rebuildPlanFromSelection()
    }

    public func clearVisibleTrashSelection() {
        guard phase == .results || phase == .finished else { return }
        if isAllResultKindsIncluded {
            clearTrashSelection()
            return
        }

        selectedTrashPaths = selectedTrashPaths.filter { path in
            let kind = duplicateRecordsByPath[path]?.kind ?? FileContentAnalyzer.kind(for: path)
            return !includedResultKinds.contains(kind)
        }
        rebuildPlanFromSelection()
    }

    public func toggleSelectAllVisible() {
        if isAllVisibleSelectableChecked {
            clearVisibleTrashSelection()
        } else {
            selectAllVisibleDuplicateExtras()
        }
    }

    public func fileKind(for path: String) -> FileKind {
        duplicateRecordsByPath[path]?.kind ?? FileContentAnalyzer.kind(for: path)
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

    public var isAllResultKindsIncluded: Bool {
        includedResultKinds.count == FileKind.allCases.count
    }

    public func isResultKindIncluded(_ kind: FileKind) -> Bool {
        includedResultKinds.contains(kind)
    }

    public func setResultKind(_ kind: FileKind, included: Bool) {
        if included {
            guard includedResultKinds.insert(kind).inserted else { return }
        } else {
            guard includedResultKinds.remove(kind) != nil else { return }
        }
        rebuildFilteredResultFiles()
    }

    public func toggleResultKind(_ kind: FileKind) {
        setResultKind(kind, included: !includedResultKinds.contains(kind))
    }

    public func includeAllResultKinds() {
        let all = Set(FileKind.allCases)
        guard includedResultKinds != all else { return }
        includedResultKinds = all
        rebuildFilteredResultFiles()
    }

    public func clearAllResultKinds() {
        guard !includedResultKinds.isEmpty else { return }
        includedResultKinds = []
        rebuildFilteredResultFiles()
    }

    public func includeOnlyResultKinds(_ kinds: Set<FileKind>) {
        guard includedResultKinds != kinds else { return }
        includedResultKinds = kinds
        rebuildFilteredResultFiles()
    }

    public func resetResultFilters() {
        includedResultKinds = Set(FileKind.allCases)
        showDuplicatesOnly = false
        rebuildFilteredResultFiles()
    }

    public func setResultKindFilter(_ kind: FileKind?) {
        let target: Set<FileKind> = kind.map { [$0] } ?? Set(FileKind.allCases)
        guard includedResultKinds != target else { return }
        includedResultKinds = target
        rebuildFilteredResultFiles()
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
        includedResultKinds = Set(FileKind.allCases)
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
        includedResultKinds = Set(FileKind.allCases)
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

            var sortedSnapshot = snapshot
            var digests: [String: String] = [:]
            var duplicates: Set<String> = []
            var groupNumbers: [String: Int] = [:]
            for (index, group) in sortedSnapshot.result.groups.enumerated() {
                let groupNumber = index + 1
                for file in group.files {
                    digests[file.path] = group.sha256
                    duplicates.insert(file.path)
                    groupNumbers[file.path] = groupNumber
                }
            }

            var dupRecords: [String: FileRecord] = [:]
            dupRecords.reserveCapacity(duplicates.count)
            var duplicateInodes: Set<String> = []
            for record in sortedSnapshot.records where duplicates.contains(record.path) {
                dupRecords[record.path] = record
                duplicateInodes.insert(record.fileResourceIdentifier)
            }

            var linkCounts: [String: Int] = [:]
            if !duplicateInodes.isEmpty {
                linkCounts.reserveCapacity(duplicateInodes.count)
                for record in sortedSnapshot.records where duplicateInodes.contains(record.fileResourceIdentifier) {
                    linkCounts[record.fileResourceIdentifier, default: 0] += 1
                }
            }

            sortedSnapshot.records.sort { lhs, rhs in
                let leftGroup = groupNumbers[lhs.path]
                let rightGroup = groupNumbers[rhs.path]
                switch (leftGroup, rightGroup) {
                case let (l?, r?) where l != r:
                    return l < r
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.path < rhs.path
                }
            }

            self.snapshot = sortedSnapshot
            self.duplicateRecordsByPath = dupRecords
            self.scannedLinkCounts = linkCounts
            self.digestByPathCache = digests
            self.duplicatePathSet = duplicates
            self.duplicateGroupNumberByPath = groupNumbers

            let planned = TrashPlanner.plan(groups: sortedSnapshot.result.groups, records: sortedSnapshot.records)
            self.baselinePlan = planned
            self.skippedPathSet = Set(
                sortedSnapshot.result.skipped.map(\.path) + planned.skipped.map(\.path)
            )
            self.selectedTrashPaths = defaultDuplicateTrashSelection(for: sortedSnapshot)
            self.plan = planned
            rebuildPlanFromSelection()
            rebuildFilteredResultFiles()
            self.contentSummary = sortedSnapshot.result.kindSummary.isEmpty && !sortedSnapshot.records.isEmpty
                ? FileContentAnalyzer.summarize(records: sortedSnapshot.records)
                : sortedSnapshot.result.kindSummary
            self.scanProgress = nil
            phase = .results
        } catch ScanFailure.interrupted {
            finishCancelledScan()
        } catch {
            snapshot = nil
            plan = nil
            contentSummary = []
            scanProgress = nil
            includedResultKinds = Set(FileKind.allCases)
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

    public func beginTrashPreview(mode: RemovalMode = .trash) {
        guard phase == .results || phase == .finished else {
            return
        }
        guard let plan, !plan.pending.isEmpty else {
            errorMessage = mode == .permanentDelete
                ? "没有需要直接删除的重复文件"
                : "没有需要移到废纸篓的重复文件"
            return
        }
        pendingRemovalMode = mode
        errorMessage = nil
        phase = .confirmingTrash
    }

    public func setPendingRemovalMode(_ mode: RemovalMode) {
        guard phase == .confirmingTrash else {
            return
        }
        pendingRemovalMode = mode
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

        let mode = pendingRemovalMode
        phase = .moving
        errorMessage = nil
        let cancellation = ScanCancellation()
        self.cancellation = cancellation
        let trasher = self.trasher

        let result = await Task.detached(priority: .userInitiated) {
            trasher.apply(plan, mode: mode, cancellation: cancellation)
        }.value

        applyResult = result
        phase = .finished
        self.cancellation = nil
        await rescanPreservingApplyResult()
    }

    public func canRemoveSingleFile(_ path: String) -> Bool {
        guard !isBusy, phase == .results || phase == .finished else {
            return false
        }
        return PathGuard.isRemovable(path)
    }

    public func removeSingleFile(at path: String, mode: RemovalMode) async {
        guard canRemoveSingleFile(path) else {
            errorMessage = "系统保护路径，禁止删除：\(path)"
            return
        }

        phase = .moving
        errorMessage = nil
        pendingRemovalMode = mode
        let remover = self.itemRemover
        let record = resultFiles.first { $0.path == path }
        let removedItem = TrashItem(
            path: path,
            logicalSize: record?.logicalSize ?? 0,
            allocatedSize: record?.allocatedSize ?? 0
        )

        do {
            try await Task.detached(priority: .userInitiated) {
                try remover.remove(path: path, mode: mode)
            }.value

            applyResult = TrashApplyResult(moved: [removedItem], failed: [], mode: mode)
            if selectedFilePath == path {
                selectedFilePath = nil
                selectedFileAnalysis = nil
            }
            phase = .finished
            await rescanPreservingApplyResult()
        } catch {
            phase = snapshot == nil ? .idle : .results
            let actionTitle = mode == .permanentDelete ? "直接删除" : "移到回收站"
            errorMessage = "\(actionTitle)失败：\(error.localizedDescription)"
        }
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
        includedResultKinds = Set(FileKind.allCases)
        scanProgress = nil
        clearResultCaches()
        resetTrashSelection()
        phase = .idle
        errorMessage = "扫描已取消"
    }

    private func clearResultCaches() {
        cachedFilteredResultFiles = nil
        duplicateRecordsByPath = [:]
        digestByPathCache = [:]
        duplicateGroupNumberByPath = [:]
        scannedLinkCounts = [:]
        duplicatePathSet = []
        skippedPathSet = []
        roleByPath = [:]
    }

    private func rebuildFilteredResultFiles() {
        guard showDuplicatesOnly || !isAllResultKindsIncluded else {
            cachedFilteredResultFiles = nil
            return
        }
        cachedFilteredResultFiles = resultFiles.filter { record in
            if !includedResultKinds.contains(record.kind) {
                return false
            }
            if showDuplicatesOnly && !duplicatePathSet.contains(record.path) {
                return false
            }
            return true
        }
    }

    private func defaultDuplicateTrashSelection(for snapshot: ScanSnapshot) -> Set<String> {
        var selected: Set<String> = []
        for group in snapshot.result.groups {
            let eligible = group.files
                .map(\.path)
                .sorted()
                .filter { !isSkippedFromTrash($0) }
            guard eligible.count >= 2 else {
                continue
            }
            // Keep the first copy in each duplicate group; check all extra duplicate copies.
            for path in eligible.dropFirst() {
                selected.insert(path)
            }
        }
        return selected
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
            guard let record = duplicateRecordsByPath[path] else {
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
            guard let record = duplicateRecordsByPath[item.path] else {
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
