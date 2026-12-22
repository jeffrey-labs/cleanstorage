import Darwin
import Foundation

private struct DirectoryIdentity: Hashable {
    let device: dev_t
    let inode: ino_t
}

private struct PendingEntry {
    let canonicalPath: String
    let isRootEntry: Bool
}

public struct FileEnumerator: Sendable {
    private static let autoreleaseBatchSize = 256
    private static let resourceKeysArray = Array(FileMetadataReader.resourceKeys)

    private let datalessDetector: any DatalessDetecting
    private let cancellation: ScanCancellation

    public init(
        datalessDetector: any DatalessDetecting = SystemDatalessDetector(),
        cancellation: ScanCancellation = ScanCancellation()
    ) {
        self.datalessDetector = datalessDetector
        self.cancellation = cancellation
    }

    public func enumerate(
        path: String,
        includedKinds: Set<FileKind>? = nil,
        progress: ScanProgressHandler? = nil
    ) throws -> EnumerationResult {
        try cancellation.throwIfCancelled()

        let requested = path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: requested, isDirectory: &isDirectory)
            || PathGuard.isSymbolicLink(requested)
        else {
            throw ScanFailure.pathNotFound(path)
        }

        if PathGuard.traversesSymbolicLink(requested) {
            return EnumerationResult(
                files: [],
                skipped: [SkippedItem(path: PathGuard.listingPath(requested), reason: "symlink")],
                dataless: []
            )
        }

        if PathGuard.isInsidePackageOrRepository(requested) {
            return EnumerationResult(
                files: [],
                skipped: [SkippedItem(path: PathGuard.listingPath(requested), reason: "package")],
                dataless: []
            )
        }

        let rootPath = PathNormalizer.canonical(requested)
        guard FileManager.default.fileExists(atPath: rootPath, isDirectory: &isDirectory) else {
            throw ScanFailure.pathNotFound(path)
        }

        var files: [FileRecord] = []
        var skipped: [SkippedItem] = []
        var dataless: [DatalessItem] = []
        var visitedDirectories: Set<DirectoryIdentity> = []
        var pendingDirs: [PendingEntry] = [PendingEntry(canonicalPath: rootPath, isRootEntry: true)]

        progress?(
            ScanProgress(
                stage: .enumerating,
                processedCount: 0,
                totalCount: 0,
                discoveredFileCount: 0,
                currentPath: rootPath
            )
        )

        while let entry = pendingDirs.popLast() {
            try autoreleasepool {
                try processEntry(
                    entry,
                    includedKinds: includedKinds,
                    pendingDirs: &pendingDirs,
                    files: &files,
                    skipped: &skipped,
                    dataless: &dataless,
                    visitedDirectories: &visitedDirectories,
                    progress: progress
                )
            }
        }

        files.sort { $0.path < $1.path }
        skipped.sort { $0.path < $1.path }
        dataless.sort { $0.path < $1.path }
        return EnumerationResult(files: files, skipped: skipped, dataless: dataless)
    }

    private func processEntry(
        _ entry: PendingEntry,
        includedKinds: Set<FileKind>?,
        pendingDirs: inout [PendingEntry],
        files: inout [FileRecord],
        skipped: inout [SkippedItem],
        dataless: inout [DatalessItem],
        visitedDirectories: inout Set<DirectoryIdentity>,
        progress: ScanProgressHandler?
    ) throws {
        try cancellation.throwIfCancelled()

        let canonicalPath = entry.canonicalPath
        let url = URL(fileURLWithPath: canonicalPath)

        if !entry.isRootEntry && PathGuard.isPackageOrRepositoryComponent(url.lastPathComponent) {
            skipped.append(SkippedItem(path: canonicalPath, reason: "package"))
            return
        }

        var info = stat()
        let statStatus = canonicalPath.withCString { lstat($0, &info) }
        if statStatus != 0 {
            skipped.append(SkippedItem(path: canonicalPath, reason: "unreadable"))
            return
        }

        let modeType = info.st_mode & S_IFMT
        if modeType == S_IFLNK {
            skipped.append(SkippedItem(path: canonicalPath, reason: "symlink"))
            return
        }

        if modeType == S_IFDIR {
            let identity = DirectoryIdentity(device: info.st_dev, inode: info.st_ino)
            guard visitedDirectories.insert(identity).inserted else {
                return
            }

            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: Self.resourceKeysArray,
                    options: []
                )
            } catch {
                skipped.append(SkippedItem(path: canonicalPath, reason: "unreadable"))
                return
            }

            let sortedChildren = children.sorted { $0.lastPathComponent < $1.lastPathComponent }
            let prefix = canonicalPath == "/" ? "/" : canonicalPath + "/"
            var subdirs: [PendingEntry] = []

            var index = 0
            while index < sortedChildren.count {
                let batchEnd = min(index + Self.autoreleaseBatchSize, sortedChildren.count)
                try autoreleasepool {
                    for childIndex in index..<batchEnd {
                        try cancellation.throwIfCancelled()
                        let child = sortedChildren[childIndex]
                        let childName = child.lastPathComponent
                        let childPath = prefix + childName

                        if PathGuard.isPackageOrRepositoryComponent(childName) {
                            skipped.append(SkippedItem(path: childPath, reason: "package"))
                            continue
                        }

                        var childInfo = stat()
                        let childStat = childPath.withCString { lstat($0, &childInfo) }
                        if childStat != 0 {
                            skipped.append(SkippedItem(path: childPath, reason: "unreadable"))
                            continue
                        }

                        let childMode = childInfo.st_mode & S_IFMT
                        if childMode == S_IFLNK {
                            skipped.append(SkippedItem(path: childPath, reason: "symlink"))
                            continue
                        }

                        if childMode == S_IFDIR {
                            subdirs.append(PendingEntry(canonicalPath: childPath, isRootEntry: false))
                            continue
                        }

                        guard childMode == S_IFREG else {
                            continue
                        }

                        handleRegularFile(
                            url: child,
                            canonicalPath: childPath,
                            statInfo: childInfo,
                            includedKinds: includedKinds,
                            files: &files,
                            skipped: &skipped,
                            dataless: &dataless,
                            progress: progress
                        )
                    }
                }
                index = batchEnd
            }

            for subdir in subdirs.reversed() {
                pendingDirs.append(subdir)
            }
            return
        }

        guard modeType == S_IFREG else {
            return
        }

        handleRegularFile(
            url: url,
            canonicalPath: canonicalPath,
            statInfo: info,
            includedKinds: includedKinds,
            files: &files,
            skipped: &skipped,
            dataless: &dataless,
            progress: progress
        )
    }

    private func handleRegularFile(
        url: URL,
        canonicalPath: String,
        statInfo: stat,
        includedKinds: Set<FileKind>?,
        files: inout [FileRecord],
        skipped: inout [SkippedItem],
        dataless: inout [DatalessItem],
        progress: ScanProgressHandler?
    ) {
        let kind = FileContentAnalyzer.kind(for: canonicalPath)
        if let includedKinds, !includedKinds.contains(kind) {
            return
        }

        let metadata: FileMetadata
        do {
            metadata = try FileMetadataReader.read(url: url, canonicalPath: canonicalPath, statInfo: statInfo)
        } catch {
            skipped.append(SkippedItem(path: canonicalPath, reason: "unreadable"))
            return
        }

        if datalessDetector.isDataless(url: url, values: metadata.resourceValues, bsdFlags: metadata.bsdFlags) {
            dataless.append(DatalessItem(path: metadata.path, logicalSize: metadata.logicalSize))
            return
        }

        if metadata.logicalSize == 0 {
            return
        }

        if metadata.path.withCString({ access($0, R_OK) }) != 0 {
            skipped.append(SkippedItem(path: metadata.path, reason: "permissionDenied"))
            return
        }

        files.append(
            FileRecord(
                path: metadata.path,
                logicalSize: metadata.logicalSize,
                allocatedSize: metadata.allocatedSize,
                volumeIdentifier: metadata.volumeIdentifier,
                fileResourceIdentifier: metadata.fileResourceIdentifier,
                linkCount: metadata.linkCount,
                fileContentIdentifier: metadata.fileContentIdentifier,
                kind: kind
            )
        )
        progress?(
            ScanProgress(
                stage: .enumerating,
                processedCount: files.count,
                totalCount: 0,
                discoveredFileCount: files.count,
                currentPath: metadata.path
            )
        )
    }
}
