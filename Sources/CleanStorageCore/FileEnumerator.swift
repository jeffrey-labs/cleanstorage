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

    public func enumerate(path: String) throws -> EnumerationResult {
        try enumerate(path: path, progress: nil)
    }

    public func enumerate(path: String, progress: ScanProgressHandler?) throws -> EnumerationResult {
        try cancellation.throwIfCancelled()

        let root = URL(fileURLWithPath: PathNormalizer.canonical(path))
        var isDirectory: ObjCBool = false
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
        files: inout [FileRecord],
        skipped: inout [SkippedItem],
        dataless: inout [DatalessItem],
        visitedDirectories: inout Set<String>,
        recordedFilePaths: inout Set<String>,
        progress: ScanProgressHandler?
    ) throws {
        try cancellation.throwIfCancelled()

        let metadata: FileMetadata
        do {
            metadata = try FileMetadataReader.read(url: url)
        } catch {
            skipped.append(SkippedItem(path: PathNormalizer.canonical(url.path), reason: "unreadable"))
            return
        }

        if metadata.isSymbolicLink {
            guard let targetPath = PathNormalizer.resolvedExistingPath(url.path) else {
                skipped.append(SkippedItem(path: PathNormalizer.canonical(url.path), reason: "brokenSymlink"))
                return
            }
            try walk(
                url: URL(fileURLWithPath: targetPath),
                files: &files,
                skipped: &skipped,
                dataless: &dataless,
                visitedDirectories: &visitedDirectories,
                recordedFilePaths: &recordedFilePaths,
                progress: progress
            )
            return
        }

        if metadata.isDirectory {
            let identity = metadata.volumeIdentifier + "|" + metadata.fileResourceIdentifier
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
                skipped.append(SkippedItem(path: PathNormalizer.canonical(url.path), reason: "unreadable"))
                return
            }

            for child in children.sorted(by: { $0.path < $1.path }) {
                try walk(
                    url: child,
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

        guard metadata.isRegularFile else {
            return
        }

        if recordedFilePaths.contains(metadata.path) {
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

        if !FileManager.default.isReadableFile(atPath: metadata.path) {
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
