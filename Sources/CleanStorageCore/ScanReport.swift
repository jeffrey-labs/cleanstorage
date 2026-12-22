import Foundation

public enum ScanReport {
    public static func json(_ result: ScanResult) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(result)
        return String(decoding: data, as: UTF8.self)
    }

    public static func text(_ result: ScanResult) -> String {
        var lines: [String] = [
            "scannedFileCount: \(result.scannedFileCount)",
            "reclaimableBytes: \(result.reclaimableBytes)",
            "groups: \(result.groups.count)"
        ]

        if !result.kindSummary.isEmpty {
            lines.append("kinds: \(result.kindSummary.count)")
            for item in result.kindSummary {
                lines.append("  kind: \(item.kind.rawValue) files=\(item.fileCount) bytes=\(item.totalBytes)")
            }
        }

        for (index, group) in result.groups.enumerated() {
            lines.append("group \(index + 1):")
            lines.append("  sha256: \(group.sha256)")
            lines.append("  logicalSize: \(group.logicalSize)")
            lines.append("  reclaimableBytes: \(group.reclaimableBytes)")
            if group.cloneDetectionUnavailable {
                lines.append("  cloneDetectionUnavailable: true")
            }
            for file in group.files {
                lines.append("  file: \(file.path)")
            }
        }

        lines.append("skipped: \(result.skipped.count)")
        for item in result.skipped {
            lines.append("  skipped: \(item.path) reason=\(item.reason)")
        }

        lines.append("dataless: \(result.dataless.count)")
        for item in result.dataless {
            lines.append("  dataless: \(item.path) logicalSize=\(item.logicalSize)")
        }

        return lines.joined(separator: "\n")
    }
}
