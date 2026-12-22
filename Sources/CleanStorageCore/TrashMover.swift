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

            switch verifyPending(item) {
            case .ok:
                break
            case .missing:
                failed.append(SkippedItem(path: item.path, reason: "missing"))
                continue
            case .changed:
                failed.append(SkippedItem(path: item.path, reason: "changed"))
                continue
            }

            guard hasVerifiedKeeper(for: item, in: plan) else {
                failed.append(SkippedItem(path: item.path, reason: "keeperUnavailable"))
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

    private enum Verification {
        case ok
        case missing
        case changed
    }

    private func verifyPending(_ item: TrashItem) -> Verification {
        guard FileManager.default.fileExists(atPath: item.path) else {
            return .missing
        }
        return matchesRecordedIdentity(item) ? .ok : .changed
    }

    private func hasVerifiedKeeper(for item: TrashItem, in plan: TrashPlan) -> Bool {
        guard let digest = item.sha256, !digest.isEmpty else {
            return false
        }

        return plan.kept.contains { keeper in
            keeper.path != item.path
                && keeper.sha256 == digest
                && matchesRecordedIdentity(keeper)
        }
    }

    private func matchesRecordedIdentity(_ item: TrashItem) -> Bool {
        guard let digest = item.sha256, !digest.isEmpty else {
            return false
        }
        guard !PathGuard.isSymbolicLink(item.path) else {
            return false
        }
        guard !PathGuard.isProtected(item.path) else {
            return false
        }

        let url = URL(fileURLWithPath: item.path)
        guard let current = try? FileMetadataReader.read(url: url) else {
            return false
        }
        guard current.isRegularFile, !current.isSymbolicLink else {
            return false
        }
        guard current.path == PathNormalizer.canonical(item.path) else {
            return false
        }
        if current.logicalSize != item.logicalSize
            || current.volumeIdentifier != item.volumeIdentifier
            || current.fileResourceIdentifier != item.fileResourceIdentifier
            || current.fileContentIdentifier != item.fileContentIdentifier {
            return false
        }

        guard let currentDigest = try? FileHasher.fullDigest(path: item.path) else {
            return false
        }
        return currentDigest == digest
    }
}
