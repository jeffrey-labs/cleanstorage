import Darwin
import Foundation
import XCTest

enum TestSupport {
    static func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cleanstorage-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return URL(fileURLWithPath: canonical(url.path), isDirectory: true)
    }

    static func canonical(_ path: String) -> String {
        path.withCString { pointer in
            guard let resolved = realpath(pointer, nil) else {
                return path
            }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    static func write(_ url: URL, data: Data) throws {
        try data.write(to: url)
    }

    static func write(_ url: URL, string: String) throws {
        try write(url, data: Data(string.utf8))
    }
}
