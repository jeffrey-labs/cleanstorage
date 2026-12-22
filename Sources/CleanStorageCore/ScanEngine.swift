import Foundation

public struct ScanSnapshot: Equatable, Sendable {
    public var result: ScanResult
    public var records: [FileRecord]

    public init(result: ScanResult, records: [FileRecord]) {
        self.result = result
        self.records = records
    }
}

public struct ScanEngine: Sendable {
    private let datalessDetector: any DatalessDetecting
    private let cancellation: ScanCancellation

    public init(
        datalessDetector: any DatalessDetecting = SystemDatalessDetector(),
        cancellation: ScanCancellation = ScanCancellation()
    ) {
        self.datalessDetector = datalessDetector
        self.cancellation = cancellation
    }

    public func scan(path: String, includedKinds: Set<FileKind>? = nil) throws -> ScanResult {
        try scanWithRecords(path: path, includedKinds: includedKinds).result
    }

    public func scanWithRecords(
        path: String,
        includedKinds: Set<FileKind>? = nil,
        progress: ScanProgressHandler? = nil
    ) throws -> ScanSnapshot {
        try cancellation.throwIfCancelled()

        if let includedKinds, includedKinds.isEmpty {
            throw ScanFailure.invalidInput("至少选择一个文件类型")
        }

        progress?(
            ScanProgress(
                stage: .enumerating,
                processedCount: 0,
                totalCount: 0,
                discoveredFileCount: 0,
                currentPath: path
            )
        )

        let enumeration = try FileEnumerator(
            datalessDetector: datalessDetector,
            cancellation: cancellation
        ).enumerate(path: path, includedKinds: includedKinds, progress: progress)

        progress?(
            ScanProgress(
                stage: .analyzingContent,
                processedCount: 0,
                totalCount: 0,
                discoveredFileCount: enumeration.files.count,
                currentPath: enumeration.files.first?.path
            )
        )

        let duplicates = try DuplicateFinder(
            cancellation: cancellation
        ).findDuplicates(in: enumeration.files, progress: progress)

        progress?(
            ScanProgress(
                stage: .grouping,
                processedCount: enumeration.files.count,
                totalCount: enumeration.files.count,
                discoveredFileCount: enumeration.files.count,
                currentPath: nil
            )
        )

        let groups = SpaceAccountant.apply(groups: duplicates.groups, records: enumeration.files)
        let skipped = (enumeration.skipped + duplicates.skipped).sorted { $0.path < $1.path }
        let reclaimable = groups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }

        let kindSummary = FileContentAnalyzer.summarize(records: enumeration.files)
        let result = ScanResult(
            groups: groups,
            skipped: skipped,
            dataless: enumeration.dataless,
            reclaimableBytes: reclaimable,
            scannedFileCount: enumeration.files.count,
            kindSummary: kindSummary
        )

        progress?(
            ScanProgress(
                stage: .finished,
                processedCount: enumeration.files.count,
                totalCount: enumeration.files.count,
                discoveredFileCount: enumeration.files.count,
                currentPath: nil
            )
        )
        return ScanSnapshot(result: result, records: enumeration.files)
    }
}
