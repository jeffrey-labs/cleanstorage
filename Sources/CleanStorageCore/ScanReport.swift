import Foundation

public enum ScanReport {
    public static func jsonData(_ result: ScanResult) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(result)
    }

    public static func json(_ result: ScanResult) throws -> String {
        let data = try jsonData(result)
        return String(decoding: data, as: UTF8.self)
    }

    public static func writeText(_ result: ScanResult, to handle: FileHandle) {
        func writeLine(_ line: String) {
            var lineWithNewline = line
            lineWithNewline.append("\n")
            handle.write(Data(lineWithNewline.utf8))
        }

        writeLine("scannedFileCount: \(result.scannedFileCount)")
        writeLine("reclaimableBytes: \(result.reclaimableBytes)")
        writeLine("groups: \(result.groups.count)")

        if !result.kindSummary.isEmpty {
            writeLine("kinds: \(result.kindSummary.count)")
            for item in result.kindSummary {
                writeLine("  kind: \(item.kind.rawValue) files=\(item.fileCount) bytes=\(item.totalBytes)")
            }
        }

        for (index, group) in result.groups.enumerated() {
            writeLine("group \(index + 1):")
            writeLine("  sha256: \(group.sha256)")
            writeLine("  logicalSize: \(group.logicalSize)")
            writeLine("  reclaimableBytes: \(group.reclaimableBytes)")
            if group.cloneDetectionUnavailable {
                writeLine("  cloneDetectionUnavailable: true")
            }
            for file in group.files {
                writeLine("  file: \(file.path)")
            }
        }

        writeLine("skipped: \(result.skipped.count)")
        for item in result.skipped {
            writeLine("  skipped: \(item.path) reason=\(item.reason)")
        }

        writeLine("dataless: \(result.dataless.count)")
        for item in result.dataless {
            writeLine("  dataless: \(item.path) logicalSize=\(item.logicalSize)")
        }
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
