import Foundation

public enum SuggestionKind: String, Sendable, CaseIterable {
    case installers
    case screenRecordings
    case largeFiles
    case oldFiles
    case iosBackups
    case devFolders

    public var title: String {
        switch self {
        case .installers: return "Installers and archives"
        case .screenRecordings: return "Old screen recordings"
        case .largeFiles: return "Large files"
        case .oldFiles: return "Old, unused files"
        case .iosBackups: return "iOS backups"
        case .devFolders: return "node_modules, Python venvs"
        }
    }
}

public struct Suggestion: Sendable, Identifiable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let kind: SuggestionKind
    public let bytes: Int64
    public let date: Date?
    public let detail: String

    public init(url: URL, kind: SuggestionKind, bytes: Int64, date: Date?, detail: String) {
        self.url = url
        self.kind = kind
        self.bytes = bytes
        self.date = date
        self.detail = detail
    }

    public var name: String { url.lastPathComponent }

    public var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

public struct SpotlightHit: Sendable, Hashable {
    public let url: URL
    public let size: Int64
    public let lastUsed: Date?
    public let created: Date?
    public let modified: Date?
}

public enum SuggestionRules {
    public static let largeFileBytes: Int64 = 200 * 1024 * 1024
    public static let oldFileMinimumBytes: Int64 = 10 * 1024 * 1024
    public static let unusedDays = 90
    public static let recordingDays = 30
    public static let idleProjectDays = 60
    public static let perKindLimit = 50
    public static let installerExtensions = ["dmg", "pkg", "zip", "iso", "xip"]
    public static let devFolderNames: Set<String> = ["node_modules", ".venv", "venv"]
    public static let pythonProjectMarkers = ["pyproject.toml", "requirements.txt", "uv.lock"]
    public static let devQueryTimeout: TimeInterval = 90
    public static let activityWalkLimit = 5_000
    static let activitySkippedFolders: Set<String> = ["node_modules", ".venv", "venv", ".git", "build", "dist", ".next", "target"]

    public static func cutoff(days: Int, from now: Date) -> Date {
        now.addingTimeInterval(-Double(days) * 24 * 60 * 60)
    }

    public static func folders(home: URL, _ names: [String]) -> [URL] {
        names.map { home.appendingPathComponent($0, isDirectory: true) }
    }

    public static func installersPredicate() -> NSPredicate {
        let parts = installerExtensions.map { NSPredicate(format: "kMDItemFSName LIKE[c] %@", "*.\($0)") }
        return NSCompoundPredicate(orPredicateWithSubpredicates: parts)
    }

    public static func largeFilesPredicate() -> NSPredicate {
        NSPredicate(format: "kMDItemFSSize > %lld", largeFileBytes)
    }

    public static func oldFilesPredicate(now: Date) -> NSPredicate {
        NSPredicate(
            format: "kMDItemLastUsedDate < %@ AND kMDItemFSSize > %lld",
            cutoff(days: unusedDays, from: now) as NSDate,
            oldFileMinimumBytes
        )
    }

    public static func screenRecordingsPredicate(now: Date) -> NSPredicate {
        NSPredicate(
            format: "(kMDItemFSName LIKE[c] %@ OR kMDItemIsScreenCapture == 1) AND kMDItemContentTypeTree == %@ AND kMDItemFSCreationDate < %@",
            "Screen Recording*",
            "public.movie",
            cutoff(days: recordingDays, from: now) as NSDate
        )
    }

    public static func devFoldersPredicate() -> NSPredicate {
        let names = ["node_modules", "pyvenv.cfg"] + pythonProjectMarkers
        let parts = names.map { NSPredicate(format: "kMDItemFSName == %@", $0) }
        return NSCompoundPredicate(orPredicateWithSubpredicates: parts)
    }

    public static func devFolder(for hit: URL) -> URL? {
        let name = hit.lastPathComponent
        if name == "node_modules" { return hit }
        if name == "pyvenv.cfg" {
            let parent = hit.deletingLastPathComponent()
            return devFolderNames.contains(parent.lastPathComponent) ? parent : nil
        }
        if pythonProjectMarkers.contains(name) {
            let venv = hit.deletingLastPathComponent().appendingPathComponent(".venv", isDirectory: true)
            let config = venv.appendingPathComponent("pyvenv.cfg")
            return FileManager.default.fileExists(atPath: config.path) ? venv : nil
        }
        return nil
    }

    public static func isNestedDevFolder(_ url: URL) -> Bool {
        url.deletingLastPathComponent().pathComponents.contains { devFolderNames.contains($0) }
    }

    public static func projectLastTouched(_ devFolder: URL) -> Date? {
        let project = devFolder.deletingLastPathComponent()
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        var newest: Date?
        func consider(_ url: URL) {
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return }
            if newest.map({ date > $0 }) ?? true { newest = date }
        }
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var ancestor = project.standardizedFileURL
        while ancestor.path.hasPrefix(homePath + "/") {
            for marker in [".git/index", ".git/HEAD", ".git/FETCH_HEAD", "pnpm-lock.yaml", "package-lock.json", "yarn.lock", "uv.lock"] {
                consider(ancestor.appendingPathComponent(marker))
            }
            ancestor = ancestor.deletingLastPathComponent()
        }
        guard let enumerator = FileManager.default.enumerator(
            at: project,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return nil }
        let devPath = devFolder.standardizedFileURL.path
        var visited = 0
        while let url = enumerator.nextObject() as? URL {
            visited += 1
            if visited > activityWalkLimit { return Date() }
            let name = url.lastPathComponent
            if url.standardizedFileURL.path == devPath {
                enumerator.skipDescendants()
                continue
            }
            if name == ".DS_Store" { continue }
            if activitySkippedFolders.contains(name),
               (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                enumerator.skipDescendants()
                continue
            }
            consider(url)
        }
        return newest
    }

    public static func iosBackupsRoot(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/MobileSync/Backup", isDirectory: true)
    }

    public static func iosBackups(home: URL) -> [Suggestion] {
        let root = iosBackupsRoot(home: home)
        guard let folders = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return folders.compactMap { folder in
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            let info = NSDictionary(contentsOf: folder.appendingPathComponent("Info.plist"))
            let device = info?["Device Name"] as? String ?? info?["Display Name"] as? String ?? "Unknown device"
            let date = info?["Last Backup Date"] as? Date
            let tally = SizeCalculator.measure(folder)
            let detail = date.map { "\(device), \($0.formatted(date: .abbreviated, time: .omitted))" } ?? device
            return Suggestion(url: folder, kind: .iosBackups, bytes: tally.bytes, date: date, detail: detail)
        }
        .sorted { $0.bytes > $1.bytes }
    }

    public static func describe(_ hit: SpotlightHit, kind: SuggestionKind) -> String {
        let folder = hit.url.deletingLastPathComponent().lastPathComponent
        switch kind {
        case .oldFiles:
            if let used = hit.lastUsed {
                return "\(folder), last used \(used.formatted(date: .abbreviated, time: .omitted))"
            }
            return folder
        case .screenRecordings:
            if let created = hit.created {
                return "\(folder), recorded \(created.formatted(date: .abbreviated, time: .omitted))"
            }
            return folder
        default:
            return folder
        }
    }
}
