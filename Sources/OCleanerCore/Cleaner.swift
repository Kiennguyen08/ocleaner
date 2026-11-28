import Foundation

public actor DeletionLog {
    public nonisolated let fileURL: URL
    private let formatter = ISO8601DateFormatter()

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        fileURL = home.appendingPathComponent("Library/Logs/OCleaner/deletions.log")
    }

    public func record(_ action: String, _ detail: String) {
        let line = "\(formatter.string(from: Date()))\t\(action)\t\(detail)\n"
        let fm = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

public enum Cleaner {
    public static func clean(_ target: JunkTarget, context: ScanContext, log: DeletionLog) async -> CleanOutcome {
        switch target.method {
        case .command(let tool, let arguments):
            return await runCommand(target: target, tool: tool, arguments: arguments, context: context, log: log)
        case .deleteEntries:
            return await deleteEntries(target: target, context: context, log: log)
        }
    }

    static func runCommand(
        target: JunkTarget,
        tool: String,
        arguments: [String],
        context: ScanContext,
        log: DeletionLog
    ) async -> CleanOutcome {
        guard let executable = context.tools[tool] else {
            return CleanOutcome(targetID: target.id, removed: 0, failed: 0, error: "\(tool) not found")
        }
        let commandLine = ([executable.path] + arguments).joined(separator: " ")
        await log.record("run", commandLine)
        let result = await ToolRunner.run(executable, arguments, timeout: ToolRunner.cleanTimeout)
        if result.timedOut {
            await log.record("timeout", commandLine)
            return CleanOutcome(targetID: target.id, removed: 0, failed: 0, error: "Timed out")
        }
        if let launchError = result.launchError {
            await log.record("error", "\(commandLine): \(launchError)")
            return CleanOutcome(targetID: target.id, removed: 0, failed: 0, error: launchError)
        }
        if result.status != 0 {
            let lastLine = result.output
                .split(separator: "\n")
                .last
                .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            await log.record("error", "\(commandLine): exit \(result.status) \(lastLine)")
            let message = lastLine.isEmpty ? "Exited with status \(result.status)" : lastLine
            return CleanOutcome(targetID: target.id, removed: 0, failed: 0, error: message)
        }
        return CleanOutcome(targetID: target.id, removed: 1, failed: 0, error: nil)
    }

    static func deleteEntries(target: JunkTarget, context: ScanContext, log: DeletionLog) async -> CleanOutcome {
        let entries: [URL]
        do {
            entries = try Scanner.entries(for: target, context: context)
        } catch {
            return CleanOutcome(targetID: target.id, removed: 0, failed: 0, error: "Could not read folder")
        }
        var removed = 0
        var skipped = 0
        var failed = 0
        let fm = FileManager.default
        for entry in entries {
            guard context.safety.canDeletePermanently(entry, within: target.roots) else {
                failed += 1
                await log.record("refused", entry.path)
                continue
            }
            do {
                try fm.removeItem(at: entry)
                removed += 1
                await log.record("deleted", entry.path)
            } catch {
                if isPermissionError(error) {
                    skipped += 1
                    await log.record("skipped", "\(entry.path): \(error.localizedDescription)")
                } else {
                    failed += 1
                    await log.record("failed", "\(entry.path): \(error.localizedDescription)")
                }
            }
        }
        return CleanOutcome(targetID: target.id, removed: removed, skipped: skipped, failed: failed, error: nil)
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.fileWriteNoPermission.rawValue {
            return true
        }
        var current: NSError? = nsError
        while let candidate = current {
            if candidate.domain == NSPOSIXErrorDomain && (candidate.code == Int(EPERM) || candidate.code == Int(EACCES)) {
                return true
            }
            current = candidate.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}
