import Foundation

public protocol FileTrashing: Sendable {
    func trashItem(at path: String) throws
}

public struct SystemFileTrasher: FileTrashing {
    public init() {}

    public func trashItem(at path: String) throws {
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
    }
}

public struct TrashMover: Sendable {
    private let trasher: any FileTrashing
    private let cancellation: ScanCancellation

    public init(
        trasher: any FileTrashing = SystemFileTrasher(),
        cancellation: ScanCancellation = ScanCancellation()
    ) {
        self.trasher = trasher
        self.cancellation = cancellation
    }

    public func apply(_ plan: TrashPlan) -> TrashApplyResult {
        var moved: [TrashItem] = []
        var failed: [SkippedItem] = []

        for item in plan.pending {
            if cancellation.isCancelled {
                failed.append(SkippedItem(path: item.path, reason: "interrupted"))
                continue
            }

            if PathGuard.isProtected(item.path) {
                failed.append(SkippedItem(path: item.path, reason: "protectedPath"))
                continue
            }

            do {
                let current = try FileMetadataReader.read(url: URL(fileURLWithPath: item.path))
                if current.logicalSize != item.logicalSize
                    || current.volumeIdentifier != item.volumeIdentifier
                    || current.fileResourceIdentifier != item.fileResourceIdentifier
                    || current.fileContentIdentifier != item.fileContentIdentifier {
                    failed.append(SkippedItem(path: item.path, reason: "changed"))
                    continue
                }
            } catch {
                failed.append(SkippedItem(path: item.path, reason: "missing"))
                continue
            }

            do {
                try trasher.trashItem(at: item.path)
                moved.append(item)
            } catch {
                failed.append(SkippedItem(path: item.path, reason: "trashFailed"))
            }
        }

        return TrashApplyResult(moved: moved, failed: failed)
    }
}
