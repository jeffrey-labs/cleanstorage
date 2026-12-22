import CryptoKit
import Darwin
import Foundation

public protocol FileHashing: Sendable {
    func partialDigest(path: String, logicalSize: Int64) throws -> String
    func fullDigest(path: String) throws -> String
    func fullDigest(path: String, cancellation: ScanCancellation?) throws -> String
}

extension FileHashing {
    public func fullDigest(path: String, cancellation: ScanCancellation?) throws -> String {
        try fullDigest(path: path)
    }
}

public struct LiveFileHasher: FileHashing {
    public init() {}

    public func partialDigest(path: String, logicalSize: Int64) throws -> String {
        try FileHasher.partialDigest(path: path, logicalSize: logicalSize)
    }

    public func fullDigest(path: String) throws -> String {
        try FileHasher.fullDigest(path: path, cancellation: nil)
    }

    public func fullDigest(path: String, cancellation: ScanCancellation?) throws -> String {
        try FileHasher.fullDigest(path: path, cancellation: cancellation)
    }
}

public enum FileHasher {
    public static let chunkSize = 65_536
    private static let fullReadBufferSize = 512 * 1024
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    public static func partialDigest(path: String, logicalSize: Int64) throws -> String {
        if logicalSize <= Int64(chunkSize * 2) {
            return try fullDigest(path: path)
        }

        let fd = path.withCString { open($0, O_RDONLY) }
        if fd < 0 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        defer { close(fd) }

        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var hasher = SHA256()

        let headRead = try readExactOrEOF(fd: fd, into: &buffer, count: chunkSize, offset: 0)
        if headRead > 0 {
            buffer.withUnsafeBytes { raw in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: headRead))
            }
        }

        let tailOffset = off_t(logicalSize - Int64(chunkSize))
        let tailRead = try readExactOrEOF(fd: fd, into: &buffer, count: chunkSize, offset: tailOffset)
        if tailRead > 0 {
            buffer.withUnsafeBytes { raw in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: tailRead))
            }
        }

        return hex(hasher.finalize())
    }

    public static func fullDigest(path: String, cancellation: ScanCancellation? = nil) throws -> String {
        let fd = path.withCString { open($0, O_RDONLY) }
        if fd < 0 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        defer { close(fd) }

        _ = fcntl(fd, F_NOCACHE, 1)
        _ = fcntl(fd, F_RDAHEAD, 1)

        var buffer = [UInt8](repeating: 0, count: fullReadBufferSize)
        var hasher = SHA256()

        while true {
            if let cancellation {
                try cancellation.throwIfCancelled()
            }
            let bytesRead = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return Darwin.read(fd, base, raw.count)
            }
            if bytesRead < 0 {
                if errno == EINTR {
                    continue
                }
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            if bytesRead == 0 {
                break
            }
            buffer.withUnsafeBytes { raw in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: bytesRead))
            }
        }

        return hex(hasher.finalize())
    }

    private static func readExactOrEOF(
        fd: Int32,
        into buffer: inout [UInt8],
        count: Int,
        offset: off_t
    ) throws -> Int {
        var total = 0
        while total < count {
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return pread(fd, base.advanced(by: total), count - total, offset + off_t(total))
            }
            if n < 0 {
                if errno == EINTR {
                    continue
                }
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            if n == 0 {
                break
            }
            total += n
        }
        return total
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        var output = [UInt8]()
        output.reserveCapacity(64)
        for byte in digest {
            output.append(hexDigits[Int(byte >> 4)])
            output.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: output, as: UTF8.self)
    }
}
