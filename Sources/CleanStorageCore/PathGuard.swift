import Darwin
import Foundation

public enum PathGuard {
    public static func isProtected(_ path: String) -> Bool {
        if isSymbolicLinkOrTraversesSymlink(path) {
            return true
        }
        if isInsidePackageOrRepository(path) {
            return true
        }

        let candidate = PathNormalizer.canonical(path)
        if isInsidePackageOrRepository(candidate) {
            return true
        }
        return protectedRoots.contains { root in
            candidate == root || candidate.hasPrefix(root + "/")
        }
    }

    public static func isRemovable(_ path: String) -> Bool {
        let candidate = PathNormalizer.canonical(path)
        let home = PathNormalizer.canonical(NSHomeDirectory())
        guard candidate != "/", candidate != home else {
            return false
        }
        return !isProtected(path)
    }

    public static func isInsidePackageOrRepository(_ path: String) -> Bool {
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        for part in parts where part != "/" {
            if isPackageOrRepositoryComponent(part) {
                return true
            }
        }
        return false
    }

    static func isPackageOrRepositoryComponent(_ name: String) -> Bool {
        if name == ".git" {
            return true
        }
        guard let dotIndex = name.lastIndex(of: ".") else {
            return false
        }
        let ext = name[name.index(after: dotIndex)...].lowercased()
        return packageExtensions.contains(ext)
    }

    public static func isSymbolicLink(_ path: String) -> Bool {
        var info = stat()
        let status = path.withCString { lstat($0, &info) }
        return status == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    public static func traversesSymbolicLink(_ path: String) -> Bool {
        isSymbolicLinkOrTraversesSymlink(path)
    }

    public static func listingPath(_ path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        if parent.isEmpty || parent == path {
            return PathNormalizer.canonical(path)
        }

        let parentListing: String
        if isSymbolicLink(parent) || traversesSymbolicLink(parent) {
            parentListing = listingPath(parent)
        } else {
            parentListing = PathNormalizer.canonical(parent)
        }
        return (parentListing as NSString).appendingPathComponent(name)
    }

    private static func isSymbolicLinkOrTraversesSymlink(_ path: String) -> Bool {
        if isSymbolicLink(path) {
            return true
        }

        var current = path
        while current != "/" && !current.isEmpty {
            current = (current as NSString).deletingLastPathComponent
            if current.isEmpty {
                break
            }
            if isSymbolicLink(current), !systemSymlinkRoots.contains(current) {
                return true
            }
        }
        return false
    }

    private static let systemSymlinkRoots: Set<String> = [
        "/tmp",
        "/var",
        "/etc"
    ]

    private static let packageExtensions: Set<String> = [
        "app",
        "framework",
        "bundle",
        "photoslibrary",
        "plugin",
        "appex",
        "xpc",
        "kext",
        "qlgenerator",
        "mdimporter",
        "prefpane",
        "saver",
        "wdgt"
    ]

    private static let protectedRoots: [String] = {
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
    }()
}
