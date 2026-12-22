import Foundation

public enum TrashPlanner {
    public static func plan(groups: [DuplicateGroup], records: [FileRecord]) -> TrashPlan {
        let recordsByPath = Dictionary(uniqueKeysWithValues: records.map { ($0.path, $0) })
        let scannedRecords = records
        var kept: [TrashItem] = []
        var pending: [TrashItem] = []
        var skipped: [SkippedItem] = []
        var reclaimableBytes: Int64 = 0
        var seenKept: Set<String> = []
        var seenPending: Set<String> = []

        for group in groups {
            let sortedFiles = group.files.sorted { $0.path < $1.path }
            guard let first = sortedFiles.first, let firstRecord = recordsByPath[first.path] else {
                continue
            }

            let keepKey = SpaceAccountant.storageKey(for: firstRecord)
            var movedKeys: Set<String> = []

            for file in sortedFiles {
                guard let record = recordsByPath[file.path] else { continue }
                let item = TrashItem(
                    path: record.path,
                    logicalSize: record.logicalSize,
                    allocatedSize: record.allocatedSize,
                    volumeIdentifier: record.volumeIdentifier,
                    fileResourceIdentifier: record.fileResourceIdentifier,
                    fileContentIdentifier: record.fileContentIdentifier,
                    sha256: group.sha256
                )
                let key = SpaceAccountant.storageKey(for: record)

                if key == keepKey {
                    if seenKept.insert(item.path).inserted {
                        kept.append(item)
                    }
                    continue
                }

                if PathGuard.isProtected(item.path) {
                    skipped.append(SkippedItem(path: item.path, reason: "protectedPath"))
                    continue
                }

                if seenPending.insert(item.path).inserted {
                    pending.append(item)
                }
                if movedKeys.insert(key).inserted {
                    reclaimableBytes += SpaceAccountant.reclaimableAllocatedSize(for: record, among: scannedRecords)
                }
            }
        }

        kept.sort { $0.path < $1.path }
        pending.sort { $0.path < $1.path }
        skipped.sort { $0.path < $1.path }
        return TrashPlan(
            kept: kept,
            pending: pending,
            skipped: skipped,
            reclaimableBytes: reclaimableBytes
        )
    }
}
