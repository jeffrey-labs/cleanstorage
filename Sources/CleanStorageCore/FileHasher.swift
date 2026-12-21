import CryptoKit
import Foundation

public protocol FileHashing: Sendable {
    func partialDigest(path: String, logicalSize: Int64) throws -> String
    func fullDigest(path: String) throws -> String
}

public struct LiveFileHasher: FileHashing {
    public init() {}

    public func partialDigest(path: String, logicalSize: Int64) throws -> String {
        try FileHasher.partialDigest(path: path, logicalSize: logicalSize)
    }

    public func fullDigest(path: String) throws -> String {
        try FileHasher.fullDigest(path: path)
    }
}

public enum FileHasher {
    public static let chunkSize = 65_536

    public static func partialDigest(path: String, logicalSize: Int64) throws -> String {
        if logicalSize <= Int64(chunkSize * 2) {
            return try fullDigest(path: path)
        }

        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }

        let head = try handle.read(upToCount: chunkSize) ?? Data()
        try handle.seek(toOffset: UInt64(logicalSize - Int64(chunkSize)))
        let tail = try handle.read(upToCount: chunkSize) ?? Data()

        var hasher = SHA256()
        hasher.update(data: head)
        hasher.update(data: tail)
        return hex(hasher.finalize())
    }

    public static func fullDigest(path: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
