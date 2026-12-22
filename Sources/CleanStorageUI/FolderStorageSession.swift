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
    public private(set) var progress: FolderScanProgress?
    public private(set) var errorMessage: String?
    public var searchQuery: String = ""

    private let scanner: any FolderStorageScanning
    private var cancellation: ScanCancellation?
    private var didStartInitialScan = false
    private var cachedChildrenByParent: [String: [FolderStorageItem]] = [:]
    private var cachedTotalBytesByPath: [String: Int64] = [:]
    private var unscannedFallbackItems: [FolderStorageItem] = []

    public init(scanner: any FolderStorageScanning = LiveFolderStorageScanner()) {
        self.scanner = scanner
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
