import Foundation

public enum Scanner {
    public enum ListingError: Error {
        case accessDenied
        case missing
    }

    static let measureConcurrency = 8
    static let staleSubtreeLimit = 20_000
    static let liveTempPrefixes = [
        "tmux-", "TemporaryItems", "com.apple.", "nvim", "vscode", "ssh-", ".X", "launchd", "jetbrains"
    ]
    static let genericIdentifierParts: Set<String> = [
        "com", "org", "net", "io", "app", "apps", "dev", "co", "de", "uk", "apple", "mac", "macos", "osx",
        "desktop", "helper", "agent", "client", "service", "daemon", "ui", "beta"
    ]

    public static func scanAll(_ targets: [JunkTarget], context: ScanContext) async -> [ScanResult] {
        await withTaskGroup(of: (Int, ScanResult?).self) { group in
            for (index, target) in targets.enumerated() {
                group.addTask { (index, await scan(target, context: context)) }
            }
            var collected: [(Int, ScanResult)] = []
            for await (index, result) in group {
                if let result { collected.append((index, result)) }
            }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    public static func scan(_ target: JunkTarget, context: ScanContext) async -> ScanResult? {
        if let tool = target.requiredTool, context.tools[tool] == nil { return nil }

        switch target.selector {
        case .dockerReclaimable:
            return await dockerEstimate(target, context: context)
        case .homebrewCleanupEstimate:
            return await homebrewEstimate(target, context: context)
        case .unavailableSimulators:
            return await unavailableSimulators(target, context: context)
        default:
            break
        }

        let fm = FileManager.default
        let existingRoots = target.roots.filter { fm.fileExists(atPath: $0.path) }
        if existingRoots.isEmpty {
            if target.group == .developer { return nil }
            return empty(target)
        }

        do {
            let entries = try self.entries(for: target, context: context)
            let tally = await measureConcurrently(entries)
            return ScanResult(target: target, entries: entries, bytes: tally.bytes, fileCount: tally.files, accessDenied: false)
        } catch ListingError.accessDenied {
            return ScanResult(target: target, entries: [], bytes: 0, fileCount: 0, accessDenied: true)
        } catch {
            return empty(target)
        }
    }

    static func empty(_ target: JunkTarget) -> ScanResult {
        ScanResult(target: target, entries: [], bytes: 0, fileCount: 0, accessDenied: false)
    }

    public static func measureConcurrently(_ urls: [URL]) async -> SizeTally {
        await withTaskGroup(of: SizeTally.self) { group in
            var iterator = urls.makeIterator()
            for _ in 0..<measureConcurrency {
                guard let url = iterator.next() else { break }
                group.addTask { SizeCalculator.measure(url) }
            }
            var total = SizeTally()
            while let tally = await group.next() {
                total = total + tally
                if let url = iterator.next() {
                    group.addTask { SizeCalculator.measure(url) }
                }
            }
            return total
        }
    }

    static func dockerEstimate(_ target: JunkTarget, context: ScanContext) async -> ScanResult? {
        guard let docker = context.tools["docker"] else { return nil }
        let output = await ToolRunner.run(docker, ["system", "df", "--format", "{{.Type}}\t{{.Reclaimable}}"], timeout: 15)
        guard output.succeeded else { return nil }
        let bytes = output.output
            .split(separator: "\n")
            .filter { !$0.lowercased().contains("volume") }
            .reduce(Int64(0)) { total, line in
                let value = line.split(separator: "\t").last.map(String.init) ?? ""
                return total + DockerSize.parse(value)
            }
        return ScanResult(target: target, entries: [], bytes: bytes, fileCount: 0, accessDenied: false)
    }

    static func homebrewEstimate(_ target: JunkTarget, context: ScanContext) async -> ScanResult? {
        guard let brew = context.tools["brew"] else { return nil }
        let output = await ToolRunner.run(brew, ["cleanup", "-n"], timeout: ToolRunner.defaultTimeout)
        guard output.succeeded else { return nil }
        let files = output.output.split(separator: "\n").filter { $0.hasPrefix("Would remove") }.count
        return ScanResult(
            target: target,
            entries: [],
            bytes: HomebrewSize.estimate(output.output),
            fileCount: files,
            accessDenied: false
        )
    }

    static func unavailableSimulators(_ target: JunkTarget, context: ScanContext) async -> ScanResult? {
        guard let xcrun = context.tools["xcrun"], let root = target.roots.first,
              FileManager.default.fileExists(atPath: root.path) else { return nil }
        let output = await ToolRunner.run(xcrun, ["simctl", "list", "devices", "unavailable", "-j"], timeout: 30)
        guard output.succeeded else { return nil }
        let devices = root.appendingPathComponent("Devices")
        let folders = SimulatorList.unavailableIdentifiers(output.output)
            .map { devices.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        let tally = await measureConcurrently(folders)
        return ScanResult(target: target, entries: folders, bytes: tally.bytes, fileCount: tally.files, accessDenied: false)
    }

    public static func entries(for target: JunkTarget, context: ScanContext) throws -> [URL] {
        var collected: [URL] = []
        var deniedRoots = 0
        var listedRoots = 0
        for root in target.roots {
            do {
                collected.append(contentsOf: try entries(in: root, selector: target.selector, context: context))
                listedRoots += 1
            } catch ListingError.accessDenied {
                deniedRoots += 1
            } catch {
                continue
            }
        }
        if listedRoots == 0 && deniedRoots > 0 { throw ListingError.accessDenied }
        return collected
    }

    static func entries(in root: URL, selector: EntrySelector, context: ScanContext) throws -> [URL] {
        switch selector {
        case .wholeRoot:
            guard FileManager.default.fileExists(atPath: root.path) else { throw ListingError.missing }
            return [root]
        case .dockerReclaimable, .homebrewCleanupEstimate, .unavailableSimulators:
            return []
        case .children(let excluding):
            return try children(of: root).filter { !excluding.contains($0.lastPathComponent) }
        case .childrenOfIdleApps(let excluding, let prefixes, let suffix):
            return try children(of: root).filter { url in
                let name = url.lastPathComponent
                if excluding.contains(name) { return false }
                if prefixes.contains(where: { name.hasPrefix($0) }) { return false }
                return !isRunning(name: name, stripSuffix: suffix, runningApps: context.runningApps)
            }
        case .childrenOlderThan(let age):
            let cutoff = context.now.addingTimeInterval(-age)
            return try children(of: root).filter { url in
                let name = url.lastPathComponent
                if liveTempPrefixes.contains(where: { name.hasPrefix($0) }) { return false }
                return isStale(url, cutoff: cutoff)
            }
        case .outdatedDeviceSupport:
            return DeviceSupport.outdated(in: try children(of: root))
        }
    }

    static let staleKeys: [URLResourceKey] = [
        .contentModificationDateKey, .contentAccessDateKey, .fileResourceTypeKey, .isDirectoryKey
    ]

    static func isOld(_ values: URLResourceValues, cutoff: Date) -> Bool {
        if values.fileResourceType == .socket || values.fileResourceType == .namedPipe { return false }
        let dates: [Date?] = values.isDirectory == true
            ? [values.contentModificationDate]
            : [values.contentModificationDate, values.contentAccessDate]
        guard let newest = dates.compactMap({ $0 }).max() else { return false }
        return newest < cutoff
    }

    static func isStale(_ url: URL, cutoff: Date) -> Bool {
        guard let values = try? url.resourceValues(forKeys: Set(staleKeys)), isOld(values, cutoff: cutoff) else {
            return false
        }
        guard values.isDirectory == true else { return true }
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: staleKeys,
            options: [],
            errorHandler: { _, _ in true }
        ) else { return false }
        var visited = 0
        while let child = enumerator.nextObject() as? URL {
            visited += 1
            if visited > staleSubtreeLimit { return false }
            guard let childValues = try? child.resourceValues(forKeys: Set(staleKeys)),
                  isOld(childValues, cutoff: cutoff) else { return false }
        }
        return true
    }

    static func children(of root: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: staleKeys,
                options: []
            )
            .filter { $0.lastPathComponent != ".DS_Store" }
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw ListingError.accessDenied
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES)) {
            throw ListingError.accessDenied
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw ListingError.missing
        }
    }

    static func isRunning(name: String, stripSuffix: String?, runningApps: Set<String>) -> Bool {
        var key = name
        if let stripSuffix, key.hasSuffix(stripSuffix) {
            key = String(key.dropLast(stripSuffix.count))
        }
        key = key.lowercased()
        if runningApps.contains(key) { return true }
        for app in runningApps where app.hasPrefix(key + ".") || key.hasPrefix(app + ".") {
            return true
        }
        guard !genericIdentifierParts.contains(key) else { return false }
        for app in runningApps where app.contains(".") {
            if app.split(separator: ".").contains(where: { $0 == key }) { return true }
        }
        return false
    }
}

public enum DockerSize {
    public static func totalReclaimable(_ output: String) -> Int64 {
        output.split(separator: "\n").reduce(Int64(0)) { $0 + parse(String($1)) }
    }

    public static func parse(_ line: String) -> Int64 {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let token = trimmed.split(separator: " ").first.map(String.init) ?? ""
        return UnitSize.parse(token, base: 1000)
    }
}

public enum HomebrewSize {
    public static func estimate(_ output: String) -> Int64 {
        guard let range = output.range(of: "free approximately ") else { return 0 }
        let rest = output[range.upperBound...]
        let token = rest.split(separator: " ").first.map(String.init) ?? ""
        return UnitSize.parse(token, base: 1024)
    }
}

public enum UnitSize {
    public static func parse(_ token: String, base: Double) -> Int64 {
        let digits = token.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(digits) else { return 0 }
        let unit = token.dropFirst(digits.count).uppercased()
        let exponent: Double
        switch unit {
        case "B": exponent = 0
        case "KB", "K": exponent = 1
        case "MB", "M": exponent = 2
        case "GB", "G": exponent = 3
        case "TB", "T": exponent = 4
        default: return 0
        }
        return Int64(value * pow(base, exponent))
    }
}

public enum SimulatorList {
    public static func unavailableIdentifiers(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = root["devices"] as? [String: Any] else { return [] }
        return devices.values
            .compactMap { $0 as? [[String: Any]] }
            .flatMap { $0 }
            .compactMap { $0["udid"] as? String }
            .filter { $0.allSatisfy { $0.isHexDigit || $0 == "-" } }
    }
}

public enum DeviceSupport {
    public static func majorVersion(_ name: String) -> Int? {
        let tokens = name.split(whereSeparator: { $0 == " " || $0 == "(" || $0 == ")" })
        for token in tokens {
            let parts = token.split(separator: ".")
            guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { continue }
            if let major = Int(parts[0]) { return major }
        }
        return nil
    }

    public static func outdated(in folders: [URL]) -> [URL] {
        let versions = folders.compactMap { url -> (URL, Int)? in
            guard let major = majorVersion(url.lastPathComponent) else { return nil }
            return (url, major)
        }
        guard let newest = versions.map(\.1).max() else { return [] }
        return versions.filter { $0.1 < newest }.map(\.0)
    }
}
