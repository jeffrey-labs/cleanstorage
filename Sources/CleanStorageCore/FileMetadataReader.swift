import Darwin
import Foundation

struct FileMetadata: Equatable {
    var path: String
    var logicalSize: Int64
    var allocatedSize: Int64
    var volumeIdentifier: String
    var fileResourceIdentifier: String
    var linkCount: Int
    var fileContentIdentifier: Int64?
    var isDirectory: Bool
    var isRegularFile: Bool
    var isSymbolicLink: Bool
    var bsdFlags: UInt32
    var resourceValues: URLResourceValues

    static func == (lhs: FileMetadata, rhs: FileMetadata) -> Bool {
        lhs.path == rhs.path
            && lhs.logicalSize == rhs.logicalSize
            && lhs.allocatedSize == rhs.allocatedSize
            && lhs.volumeIdentifier == rhs.volumeIdentifier
            && lhs.fileResourceIdentifier == rhs.fileResourceIdentifier
            && lhs.linkCount == rhs.linkCount
            && lhs.fileContentIdentifier == rhs.fileContentIdentifier
            && lhs.isDirectory == rhs.isDirectory
            && lhs.isRegularFile == rhs.isRegularFile
            && lhs.isSymbolicLink == rhs.isSymbolicLink
            && lhs.bsdFlags == rhs.bsdFlags
    }
}

enum FileMetadataReader {
    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .volumeIdentifierKey,
        .fileResourceIdentifierKey,
        .linkCountKey,
        .fileContentIdentifierKey,
        .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey
    ]

    static func read(url: URL) throws -> FileMetadata {
        let values = try url.resourceValues(forKeys: resourceKeys)
        var info = stat()
        let status = url.path.withCString { lstat($0, &info) }
        if status != 0 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }

        return FileMetadata(
            path: PathNormalizer.canonical(url.path),
            logicalSize: Int64(values.fileSize ?? 0),
            allocatedSize: Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0),
            volumeIdentifier: stringify(values.volumeIdentifier),
            fileResourceIdentifier: stringify(values.fileResourceIdentifier),
            linkCount: values.linkCount ?? 1,
            fileContentIdentifier: values.fileContentIdentifier.map { Int64($0) },
            isDirectory: values.isDirectory ?? false,
            isRegularFile: values.isRegularFile ?? false,
            isSymbolicLink: values.isSymbolicLink ?? false,
            bsdFlags: info.st_flags,
            resourceValues: values
        )
    }

    static func stringify(_ value: (any NSCopying & NSSecureCoding & NSObjectProtocol)?) -> String {
        guard let value else { return "" }
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: value, requiringSecureCoding: false) {
            return data.base64EncodedString()
        }
        return String(describing: value)
    }
}
