import Darwin
import Foundation

public struct FileEnumerator: Sendable {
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

        let root = URL(fileURLWithPath: PathNormalizer.canonical(requested))
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else {
            throw ScanFailure.pathNotFound(path)
        }

        var files: [FileRecord] = []
        var skipped: [SkippedItem] = []
        var dataless: [DatalessItem] = []
        var visitedDirectories: Set<String> = []
        var recordedFilePaths: Set<String> = []

        progress?(
            ScanProgress(
                stage: .enumerating,
                processedCount: 0,
                totalCount: 0,
                discoveredFileCount: 0,
                currentPath: root.path
            )
        )

        try walk(
            url: root,
            canonicalPath: root.path,
            rootPath: root.path,
            isRootEntry: true,
            includedKinds: includedKinds,
            files: &files,
            skipped: &skipped,
            dataless: &dataless,
            visitedDirectories: &visitedDirectories,
            recordedFilePaths: &recordedFilePaths,
            progress: progress
        )

        files.sort { $0.path < $1.path }
        skipped.sort { $0.path < $1.path }
        dataless.sort { $0.path < $1.path }
        return EnumerationResult(files: files, skipped: skipped, dataless: dataless)
    }

    private func walk(
        url: URL,
        canonicalPath: String,
        rootPath: String,
        isRootEntry: Bool,
        includedKinds: Set<FileKind>?,
        files: inout [FileRecord],
        skipped: inout [SkippedItem],
        dataless: inout [DatalessItem],
        visitedDirectories: inout Set<String>,
        recordedFilePaths: inout Set<String>,
        progress: ScanProgressHandler?
    ) throws {
        try cancellation.throwIfCancelled()

        if !isRootEntry && PathGuard.isPackageOrRepositoryComponent(url.lastPathComponent) {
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
            let identity = "\(info.st_dev)|\(info.st_ino)"
            if visitedDirectories.contains(identity) {
                return
            }
            visitedDirectories.insert(identity)

            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: Array(FileMetadataReader.resourceKeys),
                    options: []
                )
            } catch {
                skipped.append(SkippedItem(path: canonicalPath, reason: "unreadable"))
                return
            }

            let prefix = canonicalPath == "/" ? "/" : canonicalPath + "/"
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let childPath = prefix + child.lastPathComponent
                try walk(
                    url: child,
                    canonicalPath: childPath,
                    rootPath: rootPath,
                    isRootEntry: false,
                    includedKinds: includedKinds,
                    files: &files,
                    skipped: &skipped,
                    dataless: &dataless,
                    visitedDirectories: &visitedDirectories,
                    recordedFilePaths: &recordedFilePaths,
                    progress: progress
                )
            }
            return
        }

        guard modeType == S_IFREG else {
            return
        }

        if recordedFilePaths.contains(canonicalPath) {
            return
        }

        if let includedKinds, !includedKinds.contains(FileContentAnalyzer.kind(for: canonicalPath)) {
            recordedFilePaths.insert(canonicalPath)
            return
        }

        let metadata: FileMetadata
        do {
            metadata = try FileMetadataReader.read(url: url, canonicalPath: canonicalPath, statInfo: info)
        } catch {
            skipped.append(SkippedItem(path: canonicalPath, reason: "unreadable"))
            return
        }

        if datalessDetector.isDataless(url: url, values: metadata.resourceValues, bsdFlags: metadata.bsdFlags) {
            recordedFilePaths.insert(metadata.path)
            dataless.append(DatalessItem(path: metadata.path, logicalSize: metadata.logicalSize))
            return
        }

        if metadata.logicalSize == 0 {
            recordedFilePaths.insert(metadata.path)
            return
        }

        if metadata.path.withCString({ access($0, R_OK) }) != 0 {
            skipped.append(SkippedItem(path: metadata.path, reason: "permissionDenied"))
            return
        }

        recordedFilePaths.insert(metadata.path)
        files.append(
            FileRecord(
                path: metadata.path,
                logicalSize: metadata.logicalSize,
                allocatedSize: metadata.allocatedSize,
                volumeIdentifier: metadata.volumeIdentifier,
                fileResourceIdentifier: metadata.fileResourceIdentifier,
                linkCount: metadata.linkCount,
                fileContentIdentifier: metadata.fileContentIdentifier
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
