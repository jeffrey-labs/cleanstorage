import Foundation

public struct DuplicateFinder: Sendable {
    private let hasher: any FileHashing
    private let cancellation: ScanCancellation
    private let maxConcurrency: Int

    public init(
        hasher: any FileHashing = LiveFileHasher(),
        cancellation: ScanCancellation = ScanCancellation(),
        maxConcurrency: Int = max(1, min(ProcessInfo.processInfo.activeProcessorCount, 6))
    ) {
        self.hasher = hasher
        self.cancellation = cancellation
        self.maxConcurrency = max(1, maxConcurrency)
    }

    public func findDuplicates(in files: [FileRecord]) throws -> (groups: [DuplicateGroup], skipped: [SkippedItem]) {
        try findDuplicates(in: files, progress: nil)
    }

    public func findDuplicates(
        in files: [FileRecord],
        progress: ScanProgressHandler?
    ) throws -> (groups: [DuplicateGroup], skipped: [SkippedItem]) {
        let totalCount: Int
        var skipped: [SkippedItem] = []
        let fullDigestByPath: [String: String]
        let fullPhysicalGroups: [[FileRecord]]

        // Stage 1: size filter -> partial hash (scoped so intermediate buffers release before Stage 2).
        do {
            var countsBySize: [Int64: Int] = [:]
            countsBySize.reserveCapacity(files.count)
            for file in files {
                countsBySize[file.logicalSize, default: 0] += 1
            }

            let sizeCandidates = files.filter { (countsBySize[$0.logicalSize] ?? 0) >= 2 }
            countsBySize.removeAll(keepingCapacity: false)

            totalCount = sizeCandidates.count
            progress?(
                ScanProgress(
                    stage: .analyzingContent,
                    processedCount: 0,
                    totalCount: totalCount,
                    discoveredFileCount: files.count,
                    currentPath: sizeCandidates.first?.path
                )
            )

            guard !sizeCandidates.isEmpty else {
                return ([], [])
            }

            // Group identical physical storage objects (hard links / APFS clones) so each is hashed once.
            let physicalGroups = groupByPhysicalStorage(sizeCandidates)

            let partialState = PartialHashState()
            try runConcurrently(items: physicalGroups) { group in
                let representative = group[0]
                if let digest = try? hasher.partialDigest(path: representative.path, logicalSize: representative.logicalSize) {
                    let isFull = representative.logicalSize <= Int64(FileHasher.chunkSize * 2)
                    let count = partialState.recordSuccess(
                        group: group,
                        bucketKey: "\(representative.logicalSize)|\(digest)",
                        fullDigest: isFull ? digest : nil
                    )
                    progress?(
                        ScanProgress(
                            stage: .analyzingContent,
                            processedCount: count,
                            totalCount: totalCount,
                            discoveredFileCount: files.count,
                            currentPath: representative.path
                        )
                    )
                } else {
                    for file in group {
                        try cancellation.throwIfCancelled()
                        do {
                            let digest = try hasher.partialDigest(path: file.path, logicalSize: file.logicalSize)
                            let isFull = file.logicalSize <= Int64(FileHasher.chunkSize * 2)
                            let count = partialState.recordSuccess(
                                group: [file],
                                bucketKey: "\(file.logicalSize)|\(digest)",
                                fullDigest: isFull ? digest : nil
                            )
                            progress?(
                                ScanProgress(
                                    stage: .analyzingContent,
                                    processedCount: count,
                                    totalCount: totalCount,
                                    discoveredFileCount: files.count,
                                    currentPath: file.path
                                )
                            )
                        } catch {
                            let count = partialState.recordSkipped(file.path)
                            progress?(
                                ScanProgress(
                                    stage: .analyzingContent,
                                    processedCount: count,
                                    totalCount: totalCount,
                                    discoveredFileCount: files.count,
                                    currentPath: file.path
                                )
                            )
                        }
                    }
                }
            }

            try cancellation.throwIfCancelled()

            let partialSnapshot = partialState.takeSnapshot()
            skipped = partialSnapshot.skipped

            let fullCandidates = partialSnapshot.buckets.values
                .filter { $0.count >= 2 }
                .flatMap { $0 }

            var retainedDigests: [String: String] = [:]
            if !partialSnapshot.fullDigestByPath.isEmpty {
                retainedDigests.reserveCapacity(fullCandidates.count)
                for candidate in fullCandidates {
                    if let digest = partialSnapshot.fullDigestByPath[candidate.path] {
                        retainedDigests[candidate.path] = digest
                    }
                }
            }
            fullDigestByPath = retainedDigests
            fullPhysicalGroups = groupByPhysicalStorage(fullCandidates)
        }

        // Stage 2: full hash for partial-hash collisions.
        let fullState = FullHashState()

        try runConcurrently(items: fullPhysicalGroups) { group in
            let representative = group[0]
            if let existing = fullDigestByPath[representative.path] {
                fullState.recordSuccess(group: group, digest: existing)
                progress?(
                    ScanProgress(
                        stage: .analyzingContent,
                        processedCount: totalCount,
                        totalCount: totalCount,
                        discoveredFileCount: files.count,
                        currentPath: representative.path
                    )
                )
                return
            }

            do {
                let digest = try hasher.fullDigest(path: representative.path, cancellation: cancellation)
                fullState.recordSuccess(group: group, digest: digest)
                progress?(
                    ScanProgress(
                        stage: .analyzingContent,
                        processedCount: totalCount,
                        totalCount: totalCount,
                        discoveredFileCount: files.count,
                        currentPath: representative.path
                    )
                )
            } catch ScanFailure.interrupted {
                throw ScanFailure.interrupted
            } catch {
                for file in group {
                    try cancellation.throwIfCancelled()
                    do {
                        let digest: String
                        if let existing = fullDigestByPath[file.path] {
                            digest = existing
                        } else {
                            digest = try hasher.fullDigest(path: file.path, cancellation: cancellation)
                        }
                        fullState.recordSuccess(group: [file], digest: digest)
                    } catch ScanFailure.interrupted {
                        throw ScanFailure.interrupted
                    } catch {
                        fullState.recordSkipped(file.path)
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
        }

        try cancellation.throwIfCancelled()

        let fullSnapshot = fullState.takeSnapshot()
        skipped.append(contentsOf: fullSnapshot.skipped)

        let groups = fullSnapshot.buckets.compactMap { digest, bucket -> DuplicateGroup? in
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

    private func groupByPhysicalStorage(_ records: [FileRecord]) -> [[FileRecord]] {
        var groups: [String: [FileRecord]] = [:]
        var order: [String] = []
        for record in records {
            let key = "\(record.logicalSize)|\(SpaceAccountant.storageKey(for: record))"
            if groups[key] == nil {
                order.append(key)
            }
            groups[key, default: []].append(record)
        }
        return order.compactMap { groups[$0] }
    }

    private func runConcurrently<T: Sendable>(
        items: [T],
        work: @Sendable (T) throws -> Void
    ) throws {
        guard !items.isEmpty else { return }

        let workers = min(maxConcurrency, items.count)
        if workers <= 1 {
            for item in items {
                try cancellation.throwIfCancelled()
                try autoreleasepool {
                    try work(item)
                }
            }
            return
        }

        let coordinator = WorkCoordinator(total: items.count)
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while let index = coordinator.nextIndex() {
                if cancellation.isCancelled {
                    coordinator.recordError(ScanFailure.interrupted)
                    return
                }
                do {
                    try autoreleasepool {
                        try work(items[index])
                    }
                } catch {
                    coordinator.recordError(error)
                    return
                }
            }
        }

        if let error = coordinator.firstError() {
            throw error
        }
    }
}

private final class WorkCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private let total: Int
    private var current = 0
    private var error: Error?

    init(total: Int) {
        self.total = total
    }

    func nextIndex() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        if error != nil || current >= total {
            return nil
        }
        let value = current
        current += 1
        return value
    }

    func recordError(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        if self.error == nil {
            self.error = error
        }
    }

    func firstError() -> Error? {
        lock.lock()
        defer { lock.unlock() }
        return error
    }
}

private final class PartialHashState: @unchecked Sendable {
    private let lock = NSLock()
    private var buckets: [String: [FileRecord]] = [:]
    private var fullDigestByPath: [String: String] = [:]
    private var skipped: [SkippedItem] = []
    private var processedCount = 0

    func recordSuccess(group: [FileRecord], bucketKey: String, fullDigest: String?) -> Int {
        lock.lock()
        defer { lock.unlock() }
        buckets[bucketKey, default: []].append(contentsOf: group)
        if let fullDigest {
            for file in group {
                fullDigestByPath[file.path] = fullDigest
            }
        }
        processedCount += group.count
        return processedCount
    }

    func recordSkipped(_ path: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        skipped.append(SkippedItem(path: path, reason: "hashFailed"))
        processedCount += 1
        return processedCount
    }

    func takeSnapshot() -> (buckets: [String: [FileRecord]], fullDigestByPath: [String: String], skipped: [SkippedItem]) {
        lock.lock()
        defer { lock.unlock() }
        let result = (buckets, fullDigestByPath, skipped)
        buckets.removeAll(keepingCapacity: false)
        fullDigestByPath.removeAll(keepingCapacity: false)
        skipped.removeAll(keepingCapacity: false)
        return result
    }
}

private final class FullHashState: @unchecked Sendable {
    private let lock = NSLock()
    private var buckets: [String: [FileRecord]] = [:]
    private var skipped: [SkippedItem] = []

    func recordSuccess(group: [FileRecord], digest: String) {
        lock.lock()
        defer { lock.unlock() }
        buckets[digest, default: []].append(contentsOf: group)
    }

    func recordSkipped(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        skipped.append(SkippedItem(path: path, reason: "hashFailed"))
    }

    func takeSnapshot() -> (buckets: [String: [FileRecord]], skipped: [SkippedItem]) {
        lock.lock()
        defer { lock.unlock() }
        let result = (buckets, skipped)
        buckets.removeAll(keepingCapacity: false)
        skipped.removeAll(keepingCapacity: false)
        return result
    }
}
