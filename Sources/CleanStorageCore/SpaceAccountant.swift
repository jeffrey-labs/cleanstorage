import Foundation

public enum SpaceAccountant {
    public static func apply(groups: [DuplicateGroup], records: [FileRecord]) -> [DuplicateGroup] {
        guard !groups.isEmpty else {
            return []
        }

        var neededPaths: Set<String> = []
        for group in groups {
            for file in group.files {
                neededPaths.insert(file.path)
            }
        }

        var recordsByPath: [String: FileRecord] = [:]
        recordsByPath.reserveCapacity(neededPaths.count)
        for record in records where neededPaths.contains(record.path) {
            recordsByPath[record.path] = record
        }

        let scannedLinkCounts = scannedLinkCounts(for: records)

        return groups.map { group in
            var group = group
            let sortedFiles = group.files.sorted { $0.path < $1.path }
            group.files = sortedFiles

            var objects: [String: Int64] = [:]
            var orderedKeys: [String] = []

            for file in sortedFiles {
                guard let record = recordsByPath[file.path] else { continue }
                if PathGuard.isProtected(record.path) {
                    continue
                }
                let key = storageKey(for: record)
                if objects[key] == nil {
                    objects[key] = reclaimableSize(for: record, scannedLinkCounts: scannedLinkCounts)
                    orderedKeys.append(key)
                }
            }

            let kept = orderedKeys.first
            let reclaimable = orderedKeys
                .filter { $0 != kept }
                .reduce(Int64(0)) { $0 + (objects[$1] ?? 0) }
            group.reclaimableBytes = reclaimable
            return group
        }
    }

    public static func storageKey(for record: FileRecord) -> String {
        if let contentID = record.fileContentIdentifier {
            return "clone|\(record.volumeIdentifier)|\(contentID)"
        }
        return "file|\(record.volumeIdentifier)|\(record.fileResourceIdentifier)"
    }

    public static func scannedLinkCounts(for records: [FileRecord]) -> [String: Int] {
        var counts: [String: Int] = [:]
        counts.reserveCapacity(records.count)
        for record in records {
            counts[record.fileResourceIdentifier, default: 0] += 1
        }
        return counts
    }

    public static func reclaimableAllocatedSize(
        for record: FileRecord,
        among records: [FileRecord]
    ) -> Int64 {
        let scanned = records.filter { $0.fileResourceIdentifier == record.fileResourceIdentifier }.count
        return reclaimableSize(for: record, scannedLinkCounts: [record.fileResourceIdentifier: scanned])
    }

    public static func reclaimableSize(
        for record: FileRecord,
        scannedLinkCounts: [String: Int]
    ) -> Int64 {
        let scanned = scannedLinkCounts[record.fileResourceIdentifier] ?? 1
        if record.linkCount > scanned {
            return 0
        }
        return record.allocatedSize
    }
}
