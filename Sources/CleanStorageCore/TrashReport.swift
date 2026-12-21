import Foundation

public enum TrashReport {
    public static func preview(_ plan: TrashPlan) -> String {
        if plan.pending.isEmpty {
            var lines = ["没有需要移到废纸篓的重复文件"]
            lines.append("reclaimableBytes: \(plan.reclaimableBytes)")
            lines.append("pending: 0")
            appendSkipped(plan.skipped, to: &lines)
            return lines.joined(separator: "\n")
        }

        var lines: [String] = [
            "pending: \(plan.pending.count)",
            "reclaimableBytes: \(plan.reclaimableBytes)",
            "kept: \(plan.kept.count)"
        ]
        for item in plan.kept {
            lines.append("keep: \(item.path)")
        }
        for item in plan.pending {
            lines.append("trash: \(item.path)")
        }
        appendSkipped(plan.skipped, to: &lines)
        return lines.joined(separator: "\n")
    }

    public static func result(_ result: TrashApplyResult) -> String {
        var lines = [
            "moved: \(result.moved.count)",
            "failed: \(result.failed.count)"
        ]
        for item in result.moved {
            lines.append("moved: \(item.path)")
        }
        for item in result.failed {
            lines.append("failed: \(item.path) reason=\(item.reason)")
        }
        return lines.joined(separator: "\n")
    }

    private static func appendSkipped(_ skipped: [SkippedItem], to lines: inout [String]) {
        lines.append("skipped: \(skipped.count)")
        for item in skipped {
            lines.append("skipped: \(item.path) reason=\(item.reason)")
        }
    }
}
