import Darwin
import Foundation

enum PathNormalizer {
    static func resolvedExistingPath(_ path: String) -> String? {
        realpathString(path)
    }

    static func canonical(_ path: String) -> String {
        if let resolved = realpathString(path) {
            return resolved
        }

        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent().path
        let name = url.lastPathComponent
        if parent.isEmpty || parent == path {
            return url.standardizedFileURL.path
        }
        return (canonical(parent) as NSString).appendingPathComponent(name)
    }

    private static func realpathString(_ path: String) -> String? {
        path.withCString { pointer in
            guard let resolved = realpath(pointer, nil) else {
                return nil
            }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }
}
