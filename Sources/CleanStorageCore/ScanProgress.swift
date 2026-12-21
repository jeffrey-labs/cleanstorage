import Foundation

public enum ScanStage: String, Equatable, Sendable {
    case enumerating
    case analyzingContent
    case grouping
    case finished
}

public struct ScanProgress: Equatable, Sendable {
    public var stage: ScanStage
    public var processedCount: Int
    public var totalCount: Int
    public var discoveredFileCount: Int
    public var currentPath: String?

    public init(
        stage: ScanStage,
        processedCount: Int,
        totalCount: Int,
        discoveredFileCount: Int,
        currentPath: String?
    ) {
        self.stage = stage
        self.processedCount = processedCount
        self.totalCount = totalCount
        self.discoveredFileCount = discoveredFileCount
        self.currentPath = currentPath
    }

    public var isIndeterminate: Bool {
        stage == .enumerating
    }

    public var fractionCompleted: Double {
        switch stage {
        case .enumerating:
            return 0
        case .analyzingContent:
            guard totalCount > 0 else { return 0.9 }
            let ratio = min(1, Double(processedCount) / Double(totalCount))
            return 0.15 + (0.8 * ratio)
        case .grouping:
            return 0.97
        case .finished:
            return 1
        }
    }
}

public typealias ScanProgressHandler = @Sendable (ScanProgress) -> Void
