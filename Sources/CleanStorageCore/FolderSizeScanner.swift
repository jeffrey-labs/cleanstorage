import Darwin
import Foundation

public struct VolumeStorageInfo: Equatable, Sendable {
    public var name: String
    public var totalBytes: Int64
    public var availableBytes: Int64
    public var usedBytes: Int64

    public init(name: String, totalBytes: Int64, availableBytes: Int64) {
        self.name = name
        self.totalBytes = max(0, totalBytes)
        self.availableBytes = max(0, availableBytes)
        self.usedBytes = max(0, totalBytes - availableBytes)
    }

    public static func current(for path: String = "/") -> VolumeStorageInfo? {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]) else {
            return nil
        }

        let name = values.volumeName ?? "Macintosh HD"
        let total = Int64(values.volumeTotalCapacity ?? 0)
        let available: Int64
        if let important = values.volumeAvailableCapacityForImportantUsage {
            available = important
        } else if let basic = values.volumeAvailableCapacity {
            available = Int64(basic)
        } else {
            available = 0
        }
        return VolumeStorageInfo(name: name, totalBytes: total, availableBytes: available)
    }
}

public struct FolderStorageItem: Equatable, Identifiable, Sendable {
    public var id: String { path }
    public var path: String
    public var name: String
    public var allocatedBytes: Int64
    public var logicalBytes: Int64
    public var fileCount: Int
    public var subfolderCount: Int
    public var isAccessible: Bool
    public var isDirectory: Bool

    public init(
        path: String,
        name: String,
        allocatedBytes: Int64,
        logicalBytes: Int64,
        fileCount: Int,
        subfolderCount: Int,
        isAccessible: Bool = true,
        isDirectory: Bool = true
    ) {
        self.path = path
        self.name = name
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.fileCount = fileCount
        self.subfolderCount = subfolderCount
        self.isAccessible = isAccessible
        self.isDirectory = isDirectory
    }
}

public struct FolderScanProgress: Equatable, Sendable {
    public var scannedDirectoryCount: Int
    public var scannedFileCount: Int
    public var accumulatedBytes: Int64
    public var currentPath: String
    public var topLevelItems: [FolderStorageItem]

    public init(
        scannedDirectoryCount: Int,
        scannedFileCount: Int,
        accumulatedBytes: Int64,
        currentPath: String,
        topLevelItems: [FolderStorageItem] = []
    ) {
        self.scannedDirectoryCount = scannedDirectoryCount
        self.scannedFileCount = scannedFileCount
        self.accumulatedBytes = accumulatedBytes
        self.currentPath = currentPath
        self.topLevelItems = topLevelItems
    }
}

public typealias FolderScanProgressHandler = @Sendable (FolderScanProgress) -> Void

public struct FolderStorageSnapshot: Equatable, Sendable {
    public var rootPath: String
    public var totalAllocatedBytes: Int64
    public var totalLogicalBytes: Int64
    public var totalFileCount: Int
    public var unreadableDirectoryCount: Int
    public var volumeInfo: VolumeStorageInfo?
    public var retainedDepth: Int
    /// Children grouped by parent directory path (retained up to `retainedDepth` to keep memory bounded).
    public var childrenByParent: [String: [FolderStorageItem]]

    public init(
        rootPath: String,
        totalAllocatedBytes: Int64,
        totalLogicalBytes: Int64,
        totalFileCount: Int,
        unreadableDirectoryCount: Int,
        volumeInfo: VolumeStorageInfo?,
        retainedDepth: Int,
        childrenByParent: [String: [FolderStorageItem]]
    ) {
        self.rootPath = rootPath
        self.totalAllocatedBytes = totalAllocatedBytes
        self.totalLogicalBytes = totalLogicalBytes
        self.totalFileCount = totalFileCount
        self.unreadableDirectoryCount = unreadableDirectoryCount
        self.volumeInfo = volumeInfo
        self.retainedDepth = retainedDepth
        self.childrenByParent = childrenByParent
    }

    public func children(of path: String) -> [FolderStorageItem]? {
        childrenByParent[path]
    }
}

private struct POSIXFileIdentity: Hashable {
    let device: dev_t
    let inode: ino_t
}

private struct FolderAccumulator {
    var path: String
    var name: String
    var parentPath: String?
    var allocatedBytes: Int64 = 0
    var logicalBytes: Int64 = 0
    var fileCount: Int = 0
    var subfolderCount: Int = 0
    var isAccessible: Bool = true
}

private struct PendingFolderFrame {
    let path: String
    let depth: Int
    /// Ancestor keys in `accumulators` (length <= maxRetainedDepth + 1) that should receive this subtree's totals.
    let retainedAncestors: [String]
}

public struct FolderSizeScanner: Sendable {
    private static let defaultRetainedDepth = 3
    private static let maxRetainedFolders = 20_000
    private static let progressEmitInterval = 256

    /// Virtual or duplicate-mount paths skipped only when scanning `/` directly.
    private static let rootVirtualExclusions: Set<String> = [
        "/dev",
        "/Volumes",
        "/System/Volumes/Data",
        "/System/Volumes/VM",
        "/System/Volumes/Preboot",
        "/System/Volumes/Update",
        "/System/Volumes/xarts",
        "/System/Volumes/iSCPreboot",
        "/System/Volumes/Hardware"
    ]

    private let cancellation: ScanCancellation
    private let maxRetainedDepth: Int

    public init(
        cancellation: ScanCancellation = ScanCancellation(),
        maxRetainedDepth: Int = 3
    ) {
        self.cancellation = cancellation
        self.maxRetainedDepth = max(1, maxRetainedDepth)
    }

    /// Quickly lists immediate subdirectories of `rootPath` without traversing their contents,
    /// using the same exclusion rules as `scan(rootPath:progress:)`.
    public static func listImmediateDirectories(at rootPath: String = "/") -> [FolderStorageItem] {
        let canonicalRoot = rootPath == "/" ? "/" : PathNormalizer.canonical(rootPath)
        guard let dir = canonicalRoot.withCString({ opendir($0) }) else {
            return []
        }
        defer { closedir(dir) }

        let skipVirtualMounts = (canonicalRoot == "/")
        let prefix = canonicalRoot == "/" ? "/" : canonicalRoot + "/"
        var items: [FolderStorageItem] = []

        while let entryPointer = readdir(dir) {
            let name = withUnsafePointer(to: &entryPointer.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { cStr in
                    String(cString: cStr)
                }
            }
            if name == "." || name == ".." {
                continue
            }

            let childPath = prefix + name
            if skipVirtualMounts && rootVirtualExclusions.contains(childPath) {
                continue
            }

            var childInfo = stat()
            if childPath.withCString({ lstat($0, &childInfo) }) != 0 {
                continue
            }
            guard (childInfo.st_mode & S_IFMT) == S_IFDIR else {
                continue
            }

            let accessible = childPath.withCString { access($0, R_OK | X_OK) } == 0
            items.append(
                FolderStorageItem(
                    path: childPath,
                    name: name,
                    allocatedBytes: 0,
                    logicalBytes: 0,
                    fileCount: 0,
                    subfolderCount: 0,
                    isAccessible: accessible,
                    isDirectory: true
                )
            )
        }

        items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return items
    }

    public func scan(
        rootPath: String = "/",
        progress: FolderScanProgressHandler? = nil
    ) throws -> FolderStorageSnapshot {
        try cancellation.throwIfCancelled()

        let canonicalRoot: String
        if rootPath == "/" {
            canonicalRoot = "/"
        } else {
            var rootStat = stat()
            guard rootPath.withCString({ lstat($0, &rootStat) }) == 0 else {
                throw ScanFailure.pathNotFound(rootPath)
            }
            canonicalRoot = PathNormalizer.canonical(rootPath)
        }

        var rootInfo = stat()
        guard canonicalRoot.withCString({ lstat($0, &rootInfo) }) == 0 else {
            throw ScanFailure.pathNotFound(rootPath)
        }
        guard (rootInfo.st_mode & S_IFMT) == S_IFDIR else {
            throw ScanFailure.invalidInput("所选路径不是文件夹：\(rootPath)")
        }

        let skipVirtualMounts = (canonicalRoot == "/")
        let rootName = canonicalRoot == "/"
            ? (VolumeStorageInfo.current(for: "/")?.name ?? "Macintosh HD")
            : URL(fileURLWithPath: canonicalRoot).lastPathComponent

        var accumulators: [String: FolderAccumulator] = [
            canonicalRoot: FolderAccumulator(path: canonicalRoot, name: rootName, parentPath: nil)
        ]
        var directFileBytesByParent: [String: (allocated: Int64, logical: Int64, count: Int)] = [:]
        var visitedDirs: Set<POSIXFileIdentity> = [
            POSIXFileIdentity(device: rootInfo.st_dev, inode: rootInfo.st_ino)
        ]
        var seenHardLinks: Set<POSIXFileIdentity> = []

        var stack: [PendingFolderFrame] = [
            PendingFolderFrame(path: canonicalRoot, depth: 0, retainedAncestors: [canonicalRoot])
        ]

        var scannedDirectoryCount = 0
        var scannedFileCount = 0
        var totalAllocatedBytes: Int64 = 0
        var totalLogicalBytes: Int64 = 0
        var unreadableDirectoryCount = 0

        var directChildKeys: [String] = []

        func currentTopLevelSnapshot() -> [FolderStorageItem] {
            var items: [FolderStorageItem] = []
            items.reserveCapacity(directChildKeys.count)
            for key in directChildKeys {
                guard let acc = accumulators[key] else { continue }
                items.append(
                    FolderStorageItem(
                        path: acc.path,
                        name: acc.name,
                        allocatedBytes: acc.allocatedBytes,
                        logicalBytes: acc.logicalBytes,
                        fileCount: acc.fileCount,
                        subfolderCount: acc.subfolderCount,
                        isAccessible: acc.isAccessible,
                        isDirectory: true
                    )
                )
            }
            items.sort { lhs, rhs in
                if lhs.allocatedBytes != rhs.allocatedBytes {
                    return lhs.allocatedBytes > rhs.allocatedBytes
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return items
        }

        progress?(
            FolderScanProgress(
                scannedDirectoryCount: 0,
                scannedFileCount: 0,
                accumulatedBytes: 0,
                currentPath: canonicalRoot,
                topLevelItems: []
            )
        )

        while let frame = stack.popLast() {
            try cancellation.throwIfCancelled()
            scannedDirectoryCount += 1

            if scannedDirectoryCount % Self.progressEmitInterval == 0 {
                progress?(
                    FolderScanProgress(
                        scannedDirectoryCount: scannedDirectoryCount,
                        scannedFileCount: scannedFileCount,
                        accumulatedBytes: totalAllocatedBytes,
                        currentPath: frame.path,
                        topLevelItems: currentTopLevelSnapshot()
                    )
                )
            }

            let dirPointer: UnsafeMutablePointer<DIR>? = frame.path.withCString { opendir($0) }
            guard let dir = dirPointer else {
                unreadableDirectoryCount += 1
                if var acc = accumulators[frame.path] {
                    acc.isAccessible = false
                    accumulators[frame.path] = acc
                }
                continue
            }
            defer { closedir(dir) }

            let prefix = frame.path == "/" ? "/" : frame.path + "/"
            var childAllocatedDelta: Int64 = 0
            var childLogicalDelta: Int64 = 0
            var childFileDelta = 0
            var directSubfolderCount = 0
            var subFrames: [PendingFolderFrame] = []

            while let entryPointer = readdir(dir) {
                let name = withUnsafePointer(to: &entryPointer.pointee.d_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { cStr in
                        String(cString: cStr)
                    }
                }
                if name == "." || name == ".." {
                    continue
                }

                let childPath = prefix + name
                if skipVirtualMounts && Self.rootVirtualExclusions.contains(childPath) {
                    continue
                }

                var childInfo = stat()
                if childPath.withCString({ lstat($0, &childInfo) }) != 0 {
                    continue
                }

                let modeType = childInfo.st_mode & S_IFMT
                if modeType == S_IFLNK {
                    continue
                }

                if modeType == S_IFDIR {
                    let dirID = POSIXFileIdentity(device: childInfo.st_dev, inode: childInfo.st_ino)
                    guard visitedDirs.insert(dirID).inserted else {
                        continue
                    }

                    directSubfolderCount += 1
                    let childDepth = frame.depth + 1
                    var childAncestors = frame.retainedAncestors

                    if childDepth <= maxRetainedDepth && accumulators.count < Self.maxRetainedFolders {
                        accumulators[childPath] = FolderAccumulator(
                            path: childPath,
                            name: name,
                            parentPath: frame.path
                        )
                        if childDepth == 1 {
                            directChildKeys.append(childPath)
                        }
                        childAncestors.append(childPath)
                    }

                    subFrames.append(
                        PendingFolderFrame(
                            path: childPath,
                            depth: childDepth,
                            retainedAncestors: childAncestors
                        )
                    )
                } else if modeType == S_IFREG {
                    if childInfo.st_nlink > 1 {
                        let fileID = POSIXFileIdentity(device: childInfo.st_dev, inode: childInfo.st_ino)
                        guard seenHardLinks.insert(fileID).inserted else {
                            continue
                        }
                    }

                    let isDataless = (childInfo.st_flags & UInt32(SF_DATALESS)) != 0
                    let logical = Int64(childInfo.st_size)
                    let allocated = isDataless ? Int64(0) : Int64(childInfo.st_blocks) * 512

                    childAllocatedDelta += allocated
                    childLogicalDelta += logical
                    childFileDelta += 1
                    scannedFileCount += 1
                    totalAllocatedBytes += allocated
                    totalLogicalBytes += logical
                }
            }

            if childFileDelta > 0 {
                for ancestorPath in frame.retainedAncestors {
                    if var acc = accumulators[ancestorPath] {
                        acc.allocatedBytes += childAllocatedDelta
                        acc.logicalBytes += childLogicalDelta
                        acc.fileCount += childFileDelta
                        accumulators[ancestorPath] = acc
                    }
                }
                if accumulators[frame.path] != nil {
                    var current = directFileBytesByParent[frame.path] ?? (0, 0, 0)
                    current.allocated += childAllocatedDelta
                    current.logical += childLogicalDelta
                    current.count += childFileDelta
                    directFileBytesByParent[frame.path] = current
                }
            }

            if directSubfolderCount > 0, var acc = accumulators[frame.path] {
                acc.subfolderCount = directSubfolderCount
                accumulators[frame.path] = acc
            }

            for sub in subFrames.reversed() {
                stack.append(sub)
            }
        }

        try cancellation.throwIfCancelled()

        var childrenByParent: [String: [FolderStorageItem]] = [:]
        for acc in accumulators.values {
            guard let parent = acc.parentPath else { continue }
            childrenByParent[parent, default: []].append(
                FolderStorageItem(
                    path: acc.path,
                    name: acc.name,
                    allocatedBytes: acc.allocatedBytes,
                    logicalBytes: acc.logicalBytes,
                    fileCount: acc.fileCount,
                    subfolderCount: acc.subfolderCount,
                    isAccessible: acc.isAccessible,
                    isDirectory: true
                )
            )
        }

        // Include direct files inside each retained folder as a synthetic summary entry when present.
        for (parent, direct) in directFileBytesByParent where direct.count > 0 {
            let directFilesPath = (parent == "/" ? "/" : parent + "/") + ".__direct_files__"
            childrenByParent[parent, default: []].append(
                FolderStorageItem(
                    path: directFilesPath,
                    name: "当前目录直接文件（\(direct.count) 个）",
                    allocatedBytes: direct.allocated,
                    logicalBytes: direct.logical,
                    fileCount: direct.count,
                    subfolderCount: 0,
                    isAccessible: true,
                    isDirectory: false
                )
            )
        }

        for key in childrenByParent.keys {
            childrenByParent[key]?.sort { lhs, rhs in
                if lhs.allocatedBytes != rhs.allocatedBytes {
                    return lhs.allocatedBytes > rhs.allocatedBytes
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }

        progress?(
            FolderScanProgress(
                scannedDirectoryCount: scannedDirectoryCount,
                scannedFileCount: scannedFileCount,
                accumulatedBytes: totalAllocatedBytes,
                currentPath: canonicalRoot
            )
        )

        return FolderStorageSnapshot(
            rootPath: canonicalRoot,
            totalAllocatedBytes: totalAllocatedBytes,
            totalLogicalBytes: totalLogicalBytes,
            totalFileCount: scannedFileCount,
            unreadableDirectoryCount: unreadableDirectoryCount,
            volumeInfo: VolumeStorageInfo.current(for: canonicalRoot),
            retainedDepth: maxRetainedDepth,
            childrenByParent: childrenByParent
        )
    }
}
