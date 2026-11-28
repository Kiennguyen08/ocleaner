import AppKit
import OCleanerCore
import SwiftUI

struct CleanReport: Equatable {
    let freedBytes: Int64
    let failures: [String]
}

@MainActor
final class AppModel: ObservableObject {
    enum Stage: Equatable {
        case browsing
        case confirming
        case cleaning
        case report
    }

    @Published private(set) var results: [ScanResult] = []
    @Published var selection: Set<String> = []
    @Published private(set) var isScanning = false
    @Published var stage: Stage = .browsing
    @Published private(set) var freeSpace: Int64?
    @Published private(set) var snapshotCount = 0
    @Published private(set) var report: CleanReport?
    @Published private(set) var cleaningTitle = ""

    private var tools: [String: URL]?
    private var knownIDs = Set<String>()
    private var lastScan: Date?
    private let targets = TargetCatalog.all()
    let safety = SafetyGuard()
    let log = DeletionLog()

    var cleanableSelection: [ScanResult] {
        results.filter { selection.contains($0.id) && isCleanable($0) }
    }

    var selectedBytes: Int64 {
        cleanableSelection.filter { !$0.target.sizeIsUpperBound }.reduce(0) { $0 + $1.bytes }
    }

    var selectedUpperBoundBytes: Int64 {
        cleanableSelection.filter(\.target.sizeIsUpperBound).reduce(0) { $0 + $1.bytes }
    }

    var confirmationNotes: [String] {
        cleanableSelection.compactMap(\.target.confirmationNote)
    }

    func isCleanable(_ result: ScanResult) -> Bool {
        !result.accessDenied && result.bytes > 0
    }

    func results(in group: ScanGroup) -> [ScanResult] {
        results.filter { $0.target.group == group }
    }

    func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { self.selection.contains(id) },
            set: { isOn in
                if isOn { self.selection.insert(id) } else { self.selection.remove(id) }
            }
        )
    }

    func panelOpened() {
        guard !isScanning else { return }
        let age = lastScan.map { Date().timeIntervalSince($0) } ?? .infinity
        if stage == .confirming && age > 60 { stage = .browsing }
        guard stage == .browsing, age >= 15 else { return }
        scan()
    }

    var reclaimableBytes: Int64 {
        results
            .filter { $0.target.selectedByDefault && !$0.target.sizeIsUpperBound && isCleanable($0) }
            .reduce(0) { $0 + $1.bytes }
    }

    var needsAttention: Bool {
        reclaimableBytes >= AppModel.attentionThreshold
    }

    static let attentionThreshold: Int64 = 10 * 1024 * 1024 * 1024

    func scan(refreshTools: Bool = false) {
        Task { await runScan(refreshTools: refreshTools) }
    }

    func backgroundScan() async {
        guard stage != .cleaning else { return }
        if stage == .confirming { stage = .browsing }
        await runScan(refreshTools: false)
    }

    private func runScan(refreshTools: Bool) async {
        guard !isScanning, stage != .cleaning else { return }
        if refreshTools { tools = nil }
        isScanning = true
        let context = await makeContext()
        let targets = self.targets
        var latest: [String: ScanResult] = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
        await withTaskGroup(of: (String, ScanResult?).self) { group in
            for target in targets {
                group.addTask { (target.id, await Scanner.scan(target, context: context)) }
            }
            for await (id, result) in group {
                latest[id] = result
                apply(targets.compactMap { latest[$0.id] })
            }
        }
        isScanning = false
        await refreshDiskFigures()
    }

    func requestClean() {
        guard !cleanableSelection.isEmpty else { return }
        stage = .confirming
    }

    func cancelClean() {
        stage = .browsing
    }

    func confirmClean() {
        let chosen = cleanableSelection
        guard !chosen.isEmpty, !isScanning else { return }
        stage = .cleaning
        isScanning = true
        Task {
            cleaningTitle = "Measuring"
            let measured = await performScan(chosen.map(\.target))
            let before = Dictionary(uniqueKeysWithValues: measured.map { ($0.id, $0.bytes) })
            let context = await makeContext()
            let log = self.log
            var failures: [String] = []
            for result in chosen {
                cleaningTitle = result.target.title
                let target = result.target
                let outcome = await Task.detached(priority: .userInitiated) {
                    await Cleaner.clean(target, context: context, log: log)
                }.value
                if let error = outcome.error {
                    failures.append("\(target.title): \(error)")
                } else if outcome.failed > 0 {
                    failures.append("\(target.title): \(outcome.failed) item(s) could not be removed")
                }
            }
            cleaningTitle = "Measuring"
            let rescanned = await performScan()
            let after = Dictionary(uniqueKeysWithValues: rescanned.map { ($0.id, $0.bytes) })
            let freed = before.reduce(Int64(0)) { total, pair in
                total + max(0, pair.value - (after[pair.key] ?? 0))
            }
            apply(rescanned)
            isScanning = false
            report = CleanReport(freedBytes: freed, failures: failures)
            stage = .report
            await refreshDiskFigures()
        }
    }

    func finishReport() {
        report = nil
        stage = .browsing
    }

    func revealLog() {
        let url = log.fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent().deletingLastPathComponent())
        }
    }

    private func performScan(_ subset: [JunkTarget]? = nil) async -> [ScanResult] {
        let context = await makeContext()
        let targets = subset ?? self.targets
        return await Task.detached(priority: .userInitiated) {
            await Scanner.scanAll(targets, context: context)
        }.value
    }

    private func apply(_ scanned: [ScanResult]) {
        results = scanned
        lastScan = Date()
        for result in scanned where !knownIDs.contains(result.id) {
            knownIDs.insert(result.id)
            if result.target.selectedByDefault { selection.insert(result.id) }
        }
    }

    private func refreshDiskFigures() async {
        freeSpace = DiskInfo.availableCapacity()
        snapshotCount = await Task.detached(priority: .utility) {
            await DiskInfo.localSnapshotCount()
        }.value
    }

    private func makeContext() async -> ScanContext {
        if tools == nil {
            tools = await Task.detached(priority: .userInitiated) {
                await ToolLocator.resolveAll()
            }.value
        }
        return ScanContext(runningApps: runningAppKeys(), tools: tools ?? [:], safety: safety)
    }

    private func runningAppKeys() -> Set<String> {
        var keys = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            if let identifier = app.bundleIdentifier { keys.insert(identifier.lowercased()) }
            if let name = app.localizedName { keys.insert(name.lowercased()) }
        }
        return keys
    }
}
