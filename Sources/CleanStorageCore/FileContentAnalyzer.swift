import Foundation
import UniformTypeIdentifiers

public enum FileKind: String, Equatable, Hashable, Codable, Sendable, CaseIterable {
    case image
    case video
    case audio
    case document
    case archive
    case other
}

public enum FileContentPreview: Equatable, Sendable {
    case text(String)
    case image
    case binary(hexPrefix: String)
    case unavailable(String)
}

public struct FileContentAnalysis: Equatable, Sendable {
    public var path: String
    public var kind: FileKind
    public var typeDescription: String
    public var logicalSize: Int64
    public var preview: FileContentPreview

    public init(
        path: String,
        kind: FileKind,
        typeDescription: String,
        logicalSize: Int64,
        preview: FileContentPreview
    ) {
        self.path = path
        self.kind = kind
        self.typeDescription = typeDescription
        self.logicalSize = logicalSize
        self.preview = preview
    }
}

public struct FileKindSummary: Equatable, Sendable {
    public var kind: FileKind
    public var fileCount: Int
    public var totalBytes: Int64

    public init(kind: FileKind, fileCount: Int, totalBytes: Int64) {
        self.kind = kind
        self.fileCount = fileCount
        self.totalBytes = totalBytes
    }
}

public enum FileContentAnalyzer {
    public static let previewByteLimit = 4_096
    public static let hexPreviewByteLimit = 64

    public static func kind(for path: String) -> FileKind {
        let ext = URL(fileURLWithPath: path).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else {
            return fallbackKind(forExtension: ext)
        }

        if type.conforms(to: .image) {
            return .image
        }
        if type.conforms(to: .movie) || type.conforms(to: .video) {
            return .video
        }
        if type.conforms(to: .audio) {
            return .audio
        }
        if isArchiveExtension(ext) || type.conforms(to: .zip) || type.conforms(to: .gzip) {
            return .archive
        }
        if type.conforms(to: .pdf)
            || type.conforms(to: .text)
            || type.conforms(to: .rtf)
            || type.conforms(to: .spreadsheet)
            || type.conforms(to: .presentation)
            || type.conforms(to: .sourceCode)
            || type.conforms(to: .json)
            || type.conforms(to: .xml)
            || type.conforms(to: .html)
        {
            return .document
        }

        return fallbackKind(forExtension: ext)
    }

    public static func summarize(records: [FileRecord]) -> [FileKindSummary] {
        var counts: [FileKind: (count: Int, bytes: Int64)] = [:]
        for record in records {
            let kind = kind(for: record.path)
            let current = counts[kind] ?? (0, 0)
            counts[kind] = (current.count + 1, current.bytes + record.logicalSize)
        }

        return FileKind.allCases.compactMap { kind in
            guard let value = counts[kind] else { return nil }
            return FileKindSummary(kind: kind, fileCount: value.count, totalBytes: value.bytes)
        }
    }

    public static func analyze(path: String) -> FileContentAnalysis {
        let kind = kind(for: path)
        let url = URL(fileURLWithPath: path)
        let typeDescription = typeDescription(for: path)

        guard FileManager.default.fileExists(atPath: path) else {
            return FileContentAnalysis(
                path: path,
                kind: kind,
                typeDescription: typeDescription,
                logicalSize: 0,
                preview: .unavailable("文件已不存在")
            )
        }

        let logicalSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0

        if kind == .image {
            return FileContentAnalysis(
                path: path,
                kind: kind,
                typeDescription: typeDescription,
                logicalSize: logicalSize,
                preview: .image
            )
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return FileContentAnalysis(
                path: path,
                kind: kind,
                typeDescription: typeDescription,
                logicalSize: logicalSize,
                preview: .unavailable("无法读取文件内容")
            )
        }
        defer { try? handle.close() }

        let data = (try? handle.read(upToCount: previewByteLimit)) ?? Data()
        return FileContentAnalysis(
            path: path,
            kind: kind,
            typeDescription: typeDescription,
            logicalSize: logicalSize,
            preview: preview(from: data, truncated: logicalSize > Int64(data.count))
        )
    }

    private static func preview(from data: Data, truncated: Bool) -> FileContentPreview {
        if data.contains(0) {
            return .binary(hexPrefix: hexPrefix(from: data))
        }
        if let text = String(data: data, encoding: .utf8) {
            if truncated {
                return .text(text + "…")
            }
            return .text(text)
        }
        return .binary(hexPrefix: hexPrefix(from: data))
    }

    private static func hexPrefix(from data: Data) -> String {
        data.prefix(hexPreviewByteLimit).map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    private static func typeDescription(for path: String) -> String {
        let ext = URL(fileURLWithPath: path).pathExtension
        if !ext.isEmpty, let type = UTType(filenameExtension: ext) {
            return type.localizedDescription ?? ext.uppercased()
        }
        if ext.isEmpty {
            return "未知类型"
        }
        return ext.uppercased()
    }

    private static func fallbackKind(forExtension ext: String) -> FileKind {
        switch ext.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "tif", "tiff", "bmp", "raw":
            return .image
        case "mp4", "mov", "m4v", "avi", "mkv", "webm":
            return .video
        case "mp3", "aac", "wav", "flac", "m4a", "aiff", "aif":
            return .audio
        case "pdf", "txt", "md", "rtf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv", "json", "xml", "html":
            return .document
        case "zip", "rar", "7z", "tar", "gz", "tgz", "dmg", "iso":
            return .archive
        default:
            return .other
        }
    }

    private static func isArchiveExtension(_ ext: String) -> Bool {
        ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg", "iso"].contains(ext.lowercased())
    }
}
