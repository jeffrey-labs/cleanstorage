import Foundation

public enum SpaceAccountant {
    public static func apply(groups: [DuplicateGroup], records: [FileRecord]) -> [DuplicateGroup] {
        let recordsByPath = Dictionary(uniqueKeysWithValues: records.map { ($0.path, $0) })

        return groups.map { group in
            var group = group
            let sortedFiles = group.files.sorted { $0.path < $1.path }
            group.files = sortedFiles

            var objects: [String: Int64] = [:]
            var orderedKeys: [String] = []

            for file in sortedFiles {
                guard let record = recordsByPath[file.path] else { continue }
                let key = storageKey(for: record)
                if objects[key] == nil {
                    objects[key] = record.allocatedSize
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
}
