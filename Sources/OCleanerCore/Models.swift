import Foundation

public enum ScanGroup: String, Sendable, CaseIterable {
    case systemJunk
    case developer
    case trash

    public var title: String {
        switch self {
        case .systemJunk: return "System junk"
        case .developer: return "Developer caches"
        case .trash: return "Trash"
        }
    }
}

public enum EntrySelector: Sendable, Equatable {
    case children(excluding: Set<String>)
    case childrenOfIdleApps(excluding: Set<String>, excludingPrefixes: [String], stripSuffix: String?)
    case childrenOlderThan(TimeInterval)
    case outdatedDeviceSupport
    case wholeRoot
    case dockerReclaimable
    case homebrewCleanupEstimate
    case unavailableSimulators
}

public enum CleanMethod: Sendable, Equatable {
    case deleteEntries
    case command(tool: String, arguments: [String])
}

public struct JunkTarget: Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let group: ScanGroup
    public let roots: [URL]
    public let selector: EntrySelector
    public let method: CleanMethod
    public let needsFullDiskAccess: Bool
    public let selectedByDefault: Bool
    public let confirmationNote: String?
    public let sizeIsUpperBound: Bool

    public init(
        id: String,
        title: String,
        group: ScanGroup,
        roots: [URL],
        selector: EntrySelector,
        method: CleanMethod = .deleteEntries,
        needsFullDiskAccess: Bool = false,
        selectedByDefault: Bool = true,
        confirmationNote: String? = nil,
        sizeIsUpperBound: Bool = false
    ) {
        self.id = id
        self.title = title
        self.group = group
        self.roots = roots
        self.selector = selector
        self.method = method
        self.needsFullDiskAccess = needsFullDiskAccess
        self.selectedByDefault = selectedByDefault
        self.confirmationNote = confirmationNote
        self.sizeIsUpperBound = sizeIsUpperBound
    }

    public var requiredTool: String? {
        if case .command(let tool, _) = method { return tool }
        switch selector {
        case .dockerReclaimable: return "docker"
        case .homebrewCleanupEstimate: return "brew"
        case .unavailableSimulators: return "xcrun"
        default: break
        }
        return nil
    }
}

public struct ScanResult: Sendable, Identifiable {
    public var id: String { target.id }
    public let target: JunkTarget
    public let entries: [URL]
    public let bytes: Int64
    public let fileCount: Int
    public let accessDenied: Bool

    public init(target: JunkTarget, entries: [URL], bytes: Int64, fileCount: Int, accessDenied: Bool) {
        self.target = target
        self.entries = entries
        self.bytes = bytes
        self.fileCount = fileCount
        self.accessDenied = accessDenied
    }
}

public struct CleanOutcome: Sendable {
    public let targetID: String
    public let removed: Int
    public let skipped: Int
    public let failed: Int
    public let error: String?

    public init(targetID: String, removed: Int, skipped: Int = 0, failed: Int, error: String?) {
        self.targetID = targetID
        self.removed = removed
        self.skipped = skipped
        self.failed = failed
        self.error = error
    }

    public var succeeded: Bool { error == nil && failed == 0 }
}

public struct ScanContext: Sendable {
    public let runningApps: Set<String>
    public let tools: [String: URL]
    public let safety: SafetyGuard
    public let now: Date

    public init(runningApps: Set<String>, tools: [String: URL], safety: SafetyGuard, now: Date = Date()) {
        self.runningApps = runningApps
        self.tools = tools
        self.safety = safety
        self.now = now
    }
}
