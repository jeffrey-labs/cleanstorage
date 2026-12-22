import CleanStorageCore
import Foundation
import Observation

public protocol FolderStorageScanning: Sendable {
    func scan(
        rootPath: String,
        cancellation: ScanCancellation,
        progress: FolderScanProgressHandler?
    ) throws -> FolderStorageSnapshot
}

public struct LiveFolderStorageScanner: FolderStorageScanning {
    public init() {}

    public func scan(
        rootPath: String,
        cancellation: ScanCancellation,
        progress: FolderScanProgressHandler?
    ) throws -> FolderStorageSnapshot {
        try FolderSizeScanner(cancellation: cancellation).scan(rootPath: rootPath, progress: progress)
    }
}

@MainActor
@Observable
public final class FolderStorageSession {
    public private(set) var currentPath: String = "/"
    public private(set) var snapshot: FolderStorageSnapshot?
    public private(set) var initialRootDirectories: [FolderStorageItem] = []
    public private(set) var volumeInfo: VolumeStorageInfo?
    public private(set) var isScanning: Bool = false
    public private(set) var isRemoving: Bool = false
    public private(set) var progress: FolderScanProgress?
    public private(set) var errorMessage: String?
    public private(set) var lastRemovalMessage: String?
    public var searchQuery: String = ""

    private let scanner: any FolderStorageScanning
    private let remover: any ItemRemoving
    private var cancellation: ScanCancellation?
    private var didStartInitialScan = false
    private var cachedChildrenByParent: [String: [FolderStorageItem]] = [:]
    private var cachedTotalBytesByPath: [String: Int64] = [:]
    private var unscannedFallbackItems: [FolderStorageItem] = []

    public init(
        scanner: any FolderStorageScanning = LiveFolderStorageScanner(),
        remover: any ItemRemoving = LiveItemRemover()
    ) {
        self.scanner = scanner
        self.remover = remover
        self.volumeInfo = VolumeStorageInfo.current(for: "/")
        self.initialRootDirectories = FolderSizeScanner.listImmediateDirectories(at: "/")
    }

    public func startInitialScanIfNeeded() async {
        guard !didStartInitialScan, snapshot == nil, !isScanning else {
            return
        }
        didStartInitialScan = true
        await scan(path: "/")
    }

    public func children(of path: String) -> [FolderStorageItem]? {
        cachedChildrenByParent[path]
    }

    public var hasScannedData: Bool {
        if isScanning && !(progress?.topLevelItems.isEmpty ?? true) {
            return true
        }
        return cachedChildrenByParent[currentPath] != nil
    }

    public var canNavigateUp: Bool {
        currentPath != "/"
    }

    public var currentItems: [FolderStorageItem] {
        let base: [FolderStorageItem]
        if isScanning, let live = progress?.topLevelItems, !live.isEmpty {
            base = live
        } else if let cached = cachedChildrenByParent[currentPath] {
            base = cached
        } else if currentPath == "/" {
            base = initialRootDirectories
        } else {
            base = unscannedFallbackItems
        }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return base
        }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.path.localizedCaseInsensitiveContains(trimmed)
        }
    }

    public var currentDirectoryTotalBytes: Int64 {
        if isScanning, let liveTotal = progress?.accumulatedBytes, liveTotal > 0 {
            return liveTotal
        }
        if let cachedTotal = cachedTotalBytesByPath[currentPath] {
            return cachedTotal
        }
        guard let all = cachedChildrenByParent[currentPath] else {
            return 0
        }
        return all.reduce(Int64(0)) { $0 + $1.allocatedBytes }
    }

    public var breadcrumbItems: [(title: String, path: String)] {
        let rootName = volumeInfo?.name ?? "Macintosh HD"
        if currentPath == "/" {
            return [(rootName, "/")]
        }
        var result: [(String, String)] = [(rootName, "/")]
        var running = ""
        for component in currentPath.split(separator: "/") {
            running += "/" + component
            result.append((String(component), running))
        }
        return result
    }

    public func scan(path: String) async {
        guard !isScanning else { return }

        errorMessage = nil
        searchQuery = ""
        currentPath = path
        isScanning = true
        progress = FolderScanProgress(
            scannedDirectoryCount: 0,
            scannedFileCount: 0,
            accumulatedBytes: 0,
            currentPath: path
        )

        let cancellation = ScanCancellation()
        self.cancellation = cancellation
        let scanner = self.scanner
        let relay = FolderProgressRelay { [weak self] update in
            guard let self, self.isScanning else { return }
            self.progress = update
        }

        do {
            let scanned = try await Task.detached(priority: .userInitiated) {
                try scanner.scan(rootPath: path, cancellation: cancellation) { update in
                    relay.publish(update)
                }
            }.value

            if cancellation.isCancelled {
                finishCancelled()
                return
            }

            self.snapshot = scanned
            self.mergeCache(from: scanned)
            self.unscannedFallbackItems = []
            self.currentPath = scanned.rootPath
            if let vol = scanned.volumeInfo {
                self.volumeInfo = vol
            }
            self.progress = nil
            self.isScanning = false
        } catch ScanFailure.interrupted {
            finishCancelled()
        } catch {
            self.progress = nil
            self.isScanning = false
            self.errorMessage = DisplayText.scanError(error)
        }

        self.cancellation = nil
    }

    public func openFolder(_ path: String) async {
        guard !isScanning else { return }
        if cachedChildrenByParent[path] != nil {
            searchQuery = ""
            unscannedFallbackItems = []
            currentPath = path
            return
        }
        if isAncestor(path, of: currentPath) {
            searchQuery = ""
            currentPath = path
            unscannedFallbackItems = path == "/"
                ? initialRootDirectories
                : FolderSizeScanner.listImmediateDirectories(at: path)
            return
        }
        await scan(path: path)
    }

    public func navigateUp() async {
        guard canNavigateUp, !isScanning else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
        let target = parent.isEmpty ? "/" : parent
        searchQuery = ""
        currentPath = target
        if cachedChildrenByParent[target] != nil {
            unscannedFallbackItems = []
        } else {
            unscannedFallbackItems = target == "/"
                ? initialRootDirectories
                : FolderSizeScanner.listImmediateDirectories(at: target)
        }
    }

    private func mergeCache(from scanned: FolderStorageSnapshot) {
        if cachedChildrenByParent.count > 25_000 {
            // Keep root and current ancestor chain to bound memory while preserving upward navigation.
            var keptPaths = Set(breadcrumbItems.map(\.path))
            keptPaths.insert("/")
            cachedChildrenByParent = cachedChildrenByParent.filter { keptPaths.contains($0.key) }
            cachedTotalBytesByPath = cachedTotalBytesByPath.filter { keptPaths.contains($0.key) }
        }

        cachedTotalBytesByPath[scanned.rootPath] = scanned.totalAllocatedBytes
        if scanned.childrenByParent[scanned.rootPath] == nil {
            cachedChildrenByParent[scanned.rootPath] = []
        }
        for (parent, items) in scanned.childrenByParent {
            cachedChildrenByParent[parent] = items
            for item in items where item.isDirectory {
                cachedTotalBytesByPath[item.path] = item.allocatedBytes
            }
        }
    }

    private func isAncestor(_ candidate: String, of path: String) -> Bool {
        guard candidate != path else { return false }
        if candidate == "/" {
            return path.hasPrefix("/")
        }
        return path.hasPrefix(candidate + "/")
    }

    public func cancelScan() {
        cancellation?.cancel()
    }

    public func clearError() {
        errorMessage = nil
    }

    public func clearLastRemovalMessage() {
        lastRemovalMessage = nil
    }

    public func canRemove(_ item: FolderStorageItem) -> Bool {
        guard item.isDirectory, !isScanning, !isRemoving else {
            return false
        }
        return PathGuard.isRemovable(item.path)
    }

    public func removeItem(_ item: FolderStorageItem, mode: RemovalMode) async {
        guard canRemove(item) else {
            errorMessage = "系统保护路径，禁止删除：\(item.path)"
            return
        }

        isRemoving = true
        errorMessage = nil
        lastRemovalMessage = nil
        let remover = self.remover
        let targetPath = item.path

        do {
            try await Task.detached(priority: .userInitiated) {
                try remover.remove(path: targetPath, mode: mode)
            }.value

            pruneRemovedItemFromCache(item)
            if let refreshedVolume = VolumeStorageInfo.current(for: "/") {
                volumeInfo = refreshedVolume
            }
            let verb = mode == .permanentDelete ? "已直接删除" : "已移到回收站 ♻️"
            lastRemovalMessage = "\(verb)：\(item.name)"
        } catch {
            let verb = mode == .permanentDelete ? "直接删除" : "移到回收站"
            errorMessage = "\(verb)失败：\(error.localizedDescription)"
        }

        isRemoving = false
    }

    private func pruneRemovedItemFromCache(_ item: FolderStorageItem) {
        let removedPath = item.path
        let prefix = removedPath == "/" ? "/" : removedPath + "/"

        initialRootDirectories.removeAll { $0.path == removedPath }
        unscannedFallbackItems.removeAll { $0.path == removedPath }

        for key in Array(cachedChildrenByParent.keys) {
            if key == removedPath || key.hasPrefix(prefix) {
                cachedChildrenByParent.removeValue(forKey: key)
            } else if var children = cachedChildrenByParent[key] {
                let originalCount = children.count
                children.removeAll { $0.path == removedPath }
                if children.count != originalCount {
                    cachedChildrenByParent[key] = children
                }
            }
        }

        for key in Array(cachedTotalBytesByPath.keys) {
            if key == removedPath || key.hasPrefix(prefix) {
                cachedTotalBytesByPath.removeValue(forKey: key)
            } else if isAncestor(key, of: removedPath), let existing = cachedTotalBytesByPath[key] {
                cachedTotalBytesByPath[key] = max(0, existing - item.allocatedBytes)
            }
        }

        // Also update ancestor rows in cachedChildrenByParent so displayed sizes reflect removal.
        if item.allocatedBytes > 0 {
            for (parentKey, children) in cachedChildrenByParent {
                var updated = children
                var changed = false
                for index in updated.indices {
                    if isAncestor(updated[index].path, of: removedPath) {
                        updated[index].allocatedBytes = max(0, updated[index].allocatedBytes - item.allocatedBytes)
                        updated[index].logicalBytes = max(0, updated[index].logicalBytes - item.logicalBytes)
                        updated[index].fileCount = max(0, updated[index].fileCount - item.fileCount)
                        changed = true
                    }
                }
                if changed {
                    updated.sort { $0.allocatedBytes > $1.allocatedBytes }
                    cachedChildrenByParent[parentKey] = updated
                }
            }
        }
    }

    private func finishCancelled() {
        progress = nil
        isScanning = false
        errorMessage = "存储扫描已取消"
    }
}

private final class FolderProgressRelay: @unchecked Sendable {
    private let handler: @MainActor (FolderScanProgress) -> Void
    private let lock = NSLock()
    private var latest: FolderScanProgress?
    private var scheduled = false

    init(handler: @escaping @MainActor (FolderScanProgress) -> Void) {
        self.handler = handler
    }

    func publish(_ progress: FolderScanProgress) {
        lock.lock()
        latest = progress
        let shouldSchedule = !scheduled
        if shouldSchedule {
            scheduled = true
        }
        lock.unlock()

        guard shouldSchedule else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            if let value = self.takeLatest() {
                self.handler(value)
            }
        }
    }

    private func takeLatest() -> FolderScanProgress? {
        lock.lock()
        defer { lock.unlock() }
        let value = latest
        scheduled = false
        return value
    }
}
