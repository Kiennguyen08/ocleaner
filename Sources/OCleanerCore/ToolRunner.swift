import Foundation

public struct ToolOutput: Sendable {
    public let status: Int32
    public let output: String
    public let timedOut: Bool
    public let launchError: String?

    public var succeeded: Bool { launchError == nil && !timedOut && status == 0 }
}

final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var resumed = false
    private var timedOut = false
    private var reachedEOF = false
    private var exitStatus: Int32?

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func markTimedOut() {
        lock.lock()
        timedOut = true
        lock.unlock()
    }

    func markEOF() -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        reachedEOF = true
        return exitStatus
    }

    func markExited(_ status: Int32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        exitStatus = status
        return reachedEOF
    }

    func claimResume() -> (data: Data, timedOut: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        if resumed { return nil }
        resumed = true
        return (data, timedOut)
    }
}

public enum ToolRunner {
    public static let defaultTimeout: TimeInterval = 60
    public static let cleanTimeout: TimeInterval = 30 * 60
    static let drainGrace: TimeInterval = 2

    static let basePath = [
        "/opt/homebrew/bin",
        "/opt/homebrew/sbin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin"
    ]

    public static func environment(for executable: URL) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        var path = [executable.deletingLastPathComponent().path]
        path.append(contentsOf: basePath)
        if let existing = env["PATH"] {
            path.append(contentsOf: existing.split(separator: ":").map(String.init))
        }
        var seen = Set<String>()
        env["PATH"] = path.filter { seen.insert($0).inserted }.joined(separator: ":")
        env["NO_COLOR"] = "1"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        return env
    }

    public static func run(
        _ executable: URL,
        _ arguments: [String],
        timeout: TimeInterval = defaultTimeout
    ) async -> ToolOutput {
        await withCheckedContinuation { (continuation: CheckedContinuation<ToolOutput, Never>) in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment(for: executable)
            process.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            let reader = pipe.fileHandleForReading
            let state = RunState()

            @Sendable func finish(status: Int32) {
                reader.readabilityHandler = nil
                guard let claimed = state.claimResume() else { return }
                continuation.resume(returning: ToolOutput(
                    status: status,
                    output: String(decoding: claimed.data, as: UTF8.self),
                    timedOut: claimed.timedOut,
                    launchError: nil
                ))
            }

            reader.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    if let status = state.markEOF() { finish(status: status) }
                } else {
                    state.append(chunk)
                }
            }

            process.terminationHandler = { finished in
                let status = finished.terminationStatus
                if state.markExited(status) {
                    finish(status: status)
                } else {
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + drainGrace) {
                        finish(status: status)
                    }
                }
            }

            do {
                try process.run()
            } catch {
                reader.readabilityHandler = nil
                process.terminationHandler = nil
                if state.claimResume() != nil {
                    continuation.resume(returning: ToolOutput(
                        status: -1,
                        output: "",
                        timedOut: false,
                        launchError: error.localizedDescription
                    ))
                }
                return
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                guard process.isRunning else { return }
                state.markTimedOut()
                process.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    finish(status: -1)
                }
            }
        }
    }
}
