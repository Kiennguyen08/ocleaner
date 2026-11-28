import Foundation

public enum TargetCatalog {
    public static let appBundleIdentifier = "dev.ocleaner.OCleaner"
    public static let dayInterval: TimeInterval = 24 * 60 * 60

    public static func all(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        tempRoot: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    ) -> [JunkTarget] {
        systemJunk(home: home, tempRoot: tempRoot) + developer(home: home) + [trash(home: home)]
    }

    static func systemJunk(home: URL, tempRoot: URL) -> [JunkTarget] {
        let library = home.appendingPathComponent("Library")
        let cachesHandledElsewhere: Set<String> = [
            "pip", "Yarn", "go-build", "Homebrew", appBundleIdentifier,
            "CloudKit", "GeoServices", "FamilyCircle", "PassKit", "Metadata"
        ]
        return [
            JunkTarget(
                id: "app-caches",
                title: "App caches",
                group: .systemJunk,
                roots: [library.appendingPathComponent("Caches")],
                selector: .childrenOfIdleApps(excluding: cachesHandledElsewhere, excludingPrefixes: ["com.apple."], stripSuffix: nil)
            ),
            JunkTarget(
                id: "logs",
                title: "Logs",
                group: .systemJunk,
                roots: [library.appendingPathComponent("Logs")],
                selector: .children(excluding: ["DiagnosticReports", "OCleaner"])
            ),
            JunkTarget(
                id: "temp",
                title: "Temp files",
                group: .systemJunk,
                roots: [tempRoot],
                selector: .childrenOlderThan(dayInterval)
            ),
            JunkTarget(
                id: "crash-reports",
                title: "Crash reports",
                group: .systemJunk,
                roots: [library.appendingPathComponent("Logs/DiagnosticReports")],
                selector: .children(excluding: [])
            ),
            JunkTarget(
                id: "saved-state",
                title: "Saved app state",
                group: .systemJunk,
                roots: [library.appendingPathComponent("Saved Application State")],
                selector: .childrenOfIdleApps(excluding: [appBundleIdentifier + ".savedState"], excludingPrefixes: [], stripSuffix: ".savedState")
            )
        ]
    }

    static func developer(home: URL) -> [JunkTarget] {
        let library = home.appendingPathComponent("Library")
        let xcode = library.appendingPathComponent("Developer/Xcode")
        return [
            JunkTarget(
                id: "xcode-derived-data",
                title: "Xcode build data",
                group: .developer,
                roots: [xcode.appendingPathComponent("DerivedData")],
                selector: .children(excluding: [])
            ),
            JunkTarget(
                id: "xcode-device-support",
                title: "Xcode device support",
                group: .developer,
                roots: [xcode.appendingPathComponent("iOS DeviceSupport")],
                selector: .outdatedDeviceSupport
            ),
            JunkTarget(
                id: "pip",
                title: "pip",
                group: .developer,
                roots: [library.appendingPathComponent("Caches/pip")],
                selector: .children(excluding: [])
            ),
            JunkTarget(
                id: "npm-yarn",
                title: "npm, Yarn",
                group: .developer,
                roots: [
                    home.appendingPathComponent(".npm/_cacache"),
                    library.appendingPathComponent("Caches/Yarn")
                ],
                selector: .children(excluding: [])
            ),
            JunkTarget(
                id: "gradle",
                title: "Gradle",
                group: .developer,
                roots: [home.appendingPathComponent(".gradle/caches")],
                selector: .children(excluding: [])
            ),
            JunkTarget(
                id: "go-build",
                title: "Go build cache",
                group: .developer,
                roots: [library.appendingPathComponent("Caches/go-build")],
                selector: .children(excluding: [])
            ),
            JunkTarget(
                id: "go-modules",
                title: "Go module cache",
                group: .developer,
                roots: [home.appendingPathComponent("go/pkg/mod")],
                selector: .wholeRoot,
                method: .command(tool: "go", arguments: ["clean", "-modcache"])
            ),
            JunkTarget(
                id: "uv",
                title: "uv",
                group: .developer,
                roots: [home.appendingPathComponent(".cache/uv")],
                selector: .wholeRoot,
                method: .command(tool: "uv", arguments: ["cache", "clean"])
            ),
            JunkTarget(
                id: "pnpm",
                title: "pnpm",
                group: .developer,
                roots: [library.appendingPathComponent("pnpm/store")],
                selector: .wholeRoot,
                method: .command(tool: "pnpm", arguments: ["store", "prune"]),
                sizeIsUpperBound: true
            ),
            JunkTarget(
                id: "homebrew",
                title: "Homebrew",
                group: .developer,
                roots: [library.appendingPathComponent("Caches/Homebrew")],
                selector: .homebrewCleanupEstimate,
                method: .command(tool: "brew", arguments: ["cleanup"]),
                confirmationNote: "brew cleanup also removes old installed versions of formulae and casks, not only downloads."
            ),
            JunkTarget(
                id: "simulators",
                title: "Simulators",
                group: .developer,
                roots: [library.appendingPathComponent("Developer/CoreSimulator")],
                selector: .unavailableSimulators,
                method: .command(tool: "xcrun", arguments: ["simctl", "delete", "unavailable"])
            ),
            JunkTarget(
                id: "docker",
                title: "Docker",
                group: .developer,
                roots: [],
                selector: .dockerReclaimable,
                method: .command(tool: "docker", arguments: ["system", "prune", "-f"]),
                selectedByDefault: false,
                confirmationNote: "Docker prune removes stopped containers, unused networks, dangling images and build cache.",
                sizeIsUpperBound: true
            )
        ]
    }

    static func trash(home: URL) -> JunkTarget {
        JunkTarget(
            id: "trash",
            title: "Trash",
            group: .trash,
            roots: [home.appendingPathComponent(".Trash")],
            selector: .children(excluding: []),
            needsFullDiskAccess: true,
            selectedByDefault: false,
            confirmationNote: "Emptying the Trash permanently deletes everything in it."
        )
    }
}
