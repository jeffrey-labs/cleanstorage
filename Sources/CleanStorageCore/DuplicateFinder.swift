import Foundation

public struct DuplicateFinder: Sendable {
    private let hasher: any FileHashing
    private let cancellation: ScanCancellation

    public init(
        hasher: any FileHashing = LiveFileHasher(),
        cancellation: ScanCancellation = ScanCancellation()
    ) {
        self.hasher = hasher
        self.cancellation = cancellation
    }

    public func findDuplicates(in files: [FileRecord]) throws -> (groups: [DuplicateGroup], skipped: [SkippedItem]) {
        try findDuplicates(in: files, progress: nil)
    }

    public func findDuplicates(
        in files: [FileRecord],
        progress: ScanProgressHandler?
    ) throws -> (groups: [DuplicateGroup], skipped: [SkippedItem]) {
        var skipped: [SkippedItem] = []
        let sizeCandidates = Dictionary(grouping: files, by: \.logicalSize)
            .values
            .filter { $0.count >= 2 }
            .flatMap { $0 }

        var partialBuckets: [String: [FileRecord]] = [:]
        var fullDigestByPath: [String: String] = [:]
        var processedCount = 0
        let totalCount = sizeCandidates.count

        progress?(
            ScanProgress(
                stage: .analyzingContent,
                processedCount: 0,
                totalCount: totalCount,
                discoveredFileCount: files.count,
                currentPath: sizeCandidates.first?.path
            )
        )

        for file in sizeCandidates {
            try cancellation.throwIfCancelled()
            do {
                let digest = try hasher.partialDigest(path: file.path, logicalSize: file.logicalSize)
                if file.logicalSize <= Int64(FileHasher.chunkSize * 2) {
                    fullDigestByPath[file.path] = digest
                }
                partialBuckets["\(file.logicalSize)|\(digest)", default: []].append(file)
            } catch {
                skipped.append(SkippedItem(path: file.path, reason: "hashFailed"))
            }
            processedCount += 1
            progress?(
                ScanProgress(
                    stage: .analyzingContent,
                    processedCount: processedCount,
                    totalCount: totalCount,
                    discoveredFileCount: files.count,
                    currentPath: file.path
                )
            )
        }

        var fullBuckets: [String: [FileRecord]] = [:]
        for bucket in partialBuckets.values where bucket.count >= 2 {
            for file in bucket {
                try cancellation.throwIfCancelled()
                do {
                    let digest: String
                    if let existing = fullDigestByPath[file.path] {
                        digest = existing
                    } else {
                        digest = try hasher.fullDigest(path: file.path)
                    }
                    fullBuckets[digest, default: []].append(file)
                } catch {
                    skipped.append(SkippedItem(path: file.path, reason: "hashFailed"))
                }
                progress?(
                    ScanProgress(
                        stage: .analyzingContent,
                        processedCount: totalCount,
                        totalCount: totalCount,
                        discoveredFileCount: files.count,
                        currentPath: file.path
                    )
                )
            }
        }

        let groups = fullBuckets.compactMap { digest, bucket -> DuplicateGroup? in
            guard bucket.count >= 2 else { return nil }
            let files = bucket
                .map { DuplicateFile(path: $0.path, logicalSize: $0.logicalSize, allocatedSize: $0.allocatedSize) }
                .sorted { $0.path < $1.path }
            return DuplicateGroup(
                sha256: digest,
                logicalSize: files[0].logicalSize,
                reclaimableBytes: 0,
                files: files,
                cloneDetectionUnavailable: bucket.contains { !$0.cloneDetectionAvailable }
            )
        }
        .sorted { $0.sha256 < $1.sha256 }

        skipped.sort { $0.path < $1.path }
        return (groups, skipped)
    }
}
