import Foundation

public enum PathGuard {
    public static func isProtected(_ path: String) -> Bool {
        let candidate = PathNormalizer.canonical(path)
        return protectedRoots.contains { root in
            candidate == root || candidate.hasPrefix(root + "/")
        }
    }

    private static var protectedRoots: [String] {
        let raw = [
            "/System",
            "/usr",
            "/bin",
            "/sbin",
            "/private/var/db",
            "/Library/Apple",
            (NSHomeDirectory() as NSString).appendingPathComponent("Library")
        ]
        return Array(Set(raw.map { PathNormalizer.canonical($0) } + raw)).sorted()
    }
}
