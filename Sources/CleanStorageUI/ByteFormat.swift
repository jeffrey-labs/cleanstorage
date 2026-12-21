import CleanStorageCore
import Foundation

public enum ByteFormat {
    public static func string(_ bytes: Int64) -> String {
        if bytes <= 0 {
            return "0 KB"
        }

        let formatter = ByteCountFormatter()
        formatter.allowedUnits = bytes < 1024
            ? [.useBytes]
            : [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }
}

public enum DisplayText {
    public static func skipReason(_ reason: String) -> String {
        switch reason {
        case "permissionDenied":
            return "没有读取权限"
        case "unreadable":
            return "无法读取"
        case "brokenSymlink":
            return "符号链接失效"
        case "hashFailed":
            return "哈希计算失败"
        case "protectedPath":
            return "系统保护路径，不会移动"
        case "changed":
            return "确认后文件已变化"
        case "missing":
            return "文件已不存在"
        case "trashFailed":
            return "移到废纸篓失败"
        case "interrupted":
            return "操作已中断"
        default:
            return reason
        }
    }

    public static func fileKind(_ kind: FileKind) -> String {
        switch kind {
        case .image:
            return "图片"
        case .video:
            return "视频"
        case .audio:
            return "音频"
        case .document:
            return "文档"
        case .archive:
            return "压缩包"
        case .other:
            return "其他"
        }
    }

    public static func scanStage(_ stage: ScanStage) -> String {
        switch stage {
        case .enumerating:
            return "正在遍历文件"
        case .analyzingContent:
            return "正在分析文件内容"
        case .grouping:
            return "正在整理重复组"
        case .finished:
            return "扫描完成"
        }
    }

    public static func scanError(_ error: Error) -> String {
        switch error {
        case ScanFailure.pathNotFound(let path):
            return "路径不存在：\(path)"
        case ScanFailure.invalidInput(let message):
            return message
        case ScanFailure.interrupted:
            return "扫描已取消"
        default:
            return "扫描失败：\(error.localizedDescription)"
        }
    }
}
