import Foundation

public enum ToolLocator {
    public static let knownTools = ["brew", "pnpm", "uv", "go", "docker", "xcrun"]

    public static func searchDirectories(home: URL) -> [URL] {
        [
            URL(fileURLWithPath: "/opt/homebrew/bin"),
            URL(fileURLWithPath: "/usr/local/bin"),
            home.appendingPathComponent("go/bin"),
            URL(fileURLWithPath: "/usr/local/go/bin"),
            URL(fileURLWithPath: "/usr/bin")
        ]
    }

    public static func resolveAll(
        _ names: [String] = knownTools,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) async -> [String: URL] {
        await withTaskGroup(of: (String, URL?).self) { group in
            for name in names {
                group.addTask { (name, await resolve(name, home: home)) }
            }
            var found: [String: URL] = [:]
            for await (name, url) in group {
                if let url { found[name] = url }
            }
            return found
        }
    }

    public static func resolve(_ name: String, home: URL) async -> URL? {
        let fm = FileManager.default
        for directory in searchDirectories(home: home) {
            let candidate = directory.appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        guard name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        let shell = URL(fileURLWithPath: "/bin/zsh")
        let result = await ToolRunner.run(shell, ["-lc", "command -v \(name)"], timeout: 10)
        guard result.succeeded else { return nil }
        let path = result.output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix("/") }
        guard let path, fm.isExecutableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }
}
