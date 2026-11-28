import Foundation

public enum DiskInfo {
    public static func availableCapacity(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Int64? {
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    public static func localSnapshotCount() async -> Int {
        let result = await ToolRunner.run(
            URL(fileURLWithPath: "/usr/bin/tmutil"),
            ["listlocalsnapshots", "/"],
            timeout: 10
        )
        guard result.succeeded else { return 0 }
        return result.output.split(separator: "\n").filter { $0.contains("com.apple.TimeMachine") }.count
    }
}

public enum ByteFormat {
    public static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
