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
        .totalFileAllocatedSizeKey,
        .fileContentIdentifierKey,
        .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey
    ]

    static func read(url: URL, canonicalPath: String? = nil, statInfo: stat? = nil) throws -> FileMetadata {
        let info: stat
        if let statInfo {
            info = statInfo
        } else {
            var queried = stat()
            let status = url.path.withCString { lstat($0, &queried) }
            if status != 0 {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            info = queried
        }

        let values = try url.resourceValues(forKeys: resourceKeys)
        let modeType = info.st_mode & S_IFMT
        let logicalSize = Int64(info.st_size)
        let statAllocated = Int64(info.st_blocks) * 512
        let allocatedSize = values.totalFileAllocatedSize.map(Int64.init) ?? max(statAllocated, logicalSize)

        return FileMetadata(
            path: canonicalPath ?? PathNormalizer.canonical(url.path),
            logicalSize: logicalSize,
            allocatedSize: allocatedSize,
            volumeIdentifier: String(info.st_dev),
            fileResourceIdentifier: String(info.st_ino),
            linkCount: Int(info.st_nlink),
            fileContentIdentifier: values.fileContentIdentifier.map { Int64($0) },
            isDirectory: modeType == S_IFDIR,
            isRegularFile: modeType == S_IFREG,
            isSymbolicLink: modeType == S_IFLNK,
            bsdFlags: info.st_flags,
            resourceValues: values
        )
    }
}
