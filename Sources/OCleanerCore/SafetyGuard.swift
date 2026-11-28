import Foundation

public struct SafetyGuard: Sendable {
    public let home: String
    public let tempRoot: String

    private let protectedPrefixes: [String]
    private let cacheExemptPrefixes: [String]

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        tempRoot: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    ) {
        let homePath = SafetyGuard.canonicalPath(home)
        self.home = homePath
        self.tempRoot = SafetyGuard.canonicalPath(tempRoot)
        self.protectedPrefixes = [
            "Library/Keychains",
            "Library/Mail",
            "Library/Messages",
            "Library/Containers",
            "Library/Group Containers",
            "Library/Application Support",
            "Library/Mobile Documents",
            "Library/CloudStorage",
            "Library/Logs/OCleaner",
            "Pictures/Photos Library.photoslibrary",
            "Music",
            "Dropbox",
            "Google Drive",
            "iCloud Drive"
        ].map { homePath + "/" + $0 }
        self.cacheExemptPrefixes = [
            "Library/Containers",
            "Library/Group Containers"
        ].map { homePath + "/" + $0 }
    }

    public static func canonicalPath(_ url: URL) -> String {
        let standardized = url.standardizedFileURL
        let name = standardized.lastPathComponent
        let parent = standardized.deletingLastPathComponent().resolvingSymlinksInPath()
        if standardized.path == "/" { return "/" }
        let joined = parent.appendingPathComponent(name).path
        return joined.count > 1 && joined.hasSuffix("/") ? String(joined.dropLast()) : joined
    }

    public static func canonicalDirectory(_ url: URL) -> String {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath().path
        return resolved.count > 1 && resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved
    }

    static func isStrictDescendant(_ path: String, of root: String) -> Bool {
        let prefix = root == "/" ? "/" : root + "/"
        return path.hasPrefix(prefix) && path.count > prefix.count
    }

    static func isSameOrDescendant(_ path: String, of root: String) -> Bool {
        path == root || isStrictDescendant(path, of: root)
    }

    public func isProtected(_ url: URL) -> Bool {
        let path = SafetyGuard.canonicalPath(url)
        if path == "/" || path == home { return true }
        if path.lowercased().contains(".photoslibrary") || path.lowercased().contains(".musiclibrary") {
            return true
        }
        let insideHome = SafetyGuard.isStrictDescendant(path, of: home)
        let insideTemp = SafetyGuard.isStrictDescendant(path, of: tempRoot)
        if !insideHome && !insideTemp { return true }
        for prefix in protectedPrefixes where SafetyGuard.isSameOrDescendant(path, of: prefix) {
            if cacheExemptPrefixes.contains(prefix), isInsideCachesFolder(path, under: prefix) {
                continue
            }
            return true
        }
        return false
    }

    private func isInsideCachesFolder(_ path: String, under prefix: String) -> Bool {
        let relative = path.dropFirst(prefix.count + 1)
        let components = relative.split(separator: "/")
        guard let cachesIndex = components.firstIndex(of: "Caches") else { return false }
        return cachesIndex < components.count - 1
    }

    public var iosBackupsRoot: String {
        home + "/Library/Application Support/MobileSync/Backup"
    }

    public func canMoveToTrash(_ url: URL) -> Bool {
        let path = SafetyGuard.canonicalPath(url)
        guard SafetyGuard.isStrictDescendant(path, of: home) else { return false }
        if (path as NSString).deletingLastPathComponent == iosBackupsRoot { return true }
        let relative = path.dropFirst(home.count + 1).split(separator: "/")
        guard relative.count >= 2, let top = relative.first else { return false }
        if top == "Library" || top == ".Trash" { return false }
        return !isProtected(url)
    }

    public func canDeletePermanently(_ url: URL, within roots: [URL]) -> Bool {
        let path = SafetyGuard.canonicalPath(url)
        let insideRoot = roots.contains { root in
            SafetyGuard.isStrictDescendant(path, of: SafetyGuard.canonicalDirectory(root))
        }
        return insideRoot && !isProtected(url)
    }
}
