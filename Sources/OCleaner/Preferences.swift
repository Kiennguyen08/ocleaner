import AppKit
import OCleanerCore
import ServiceManagement

@MainActor
final class Preferences: ObservableObject {
    static let scheduledScanKey = "scheduledScanEnabled"
    static let lastBackgroundScanKey = "lastBackgroundScan"
    static let schedulerIdentifier = TargetCatalog.appBundleIdentifier + ".scheduled-scan"
    static let scanInterval: TimeInterval = 24 * 60 * 60
    static let checkInterval: TimeInterval = 60 * 60

    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchAtLoginNeedsApproval = false
    @Published private(set) var scheduledScan: Bool
    @Published private(set) var hasFullDiskAccess = true
    @Published private(set) var loginItemError: String?

    private var scheduler: NSBackgroundActivityScheduler?
    private var scheduledWork: (@MainActor () async -> Void)?
    private var isRunningScheduledWork = false

    init() {
        scheduledScan = UserDefaults.standard.bool(forKey: Preferences.scheduledScanKey)
        refresh()
    }

    func refresh() {
        let status = SMAppService.mainApp.status
        launchAtLoginNeedsApproval = status == .requiresApproval
        launchAtLogin = status == .enabled || status == .requiresApproval
        if status == .enabled || status == .notRegistered { loginItemError = nil }
        hasFullDiskAccess = FullDiskAccess.isGranted()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginItemError = error.localizedDescription
        }
        refresh()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(FullDiskAccess.settingsURL)
    }

    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in NSApplication.shared.terminate(nil) }
        }
    }

    func setScheduledScan(_ enabled: Bool) {
        scheduledScan = enabled
        UserDefaults.standard.set(enabled, forKey: Preferences.scheduledScanKey)
        applySchedule()
    }

    func startScheduling(_ work: @escaping @MainActor () async -> Void) {
        scheduledWork = work
        applySchedule()
    }

    private var isDue: Bool {
        guard let last = UserDefaults.standard.object(forKey: Preferences.lastBackgroundScanKey) as? Date else {
            return true
        }
        return Date().timeIntervalSince(last) >= Preferences.scanInterval
    }

    private func runIfDue() async {
        guard scheduledScan, isDue, !isRunningScheduledWork, let work = scheduledWork else { return }
        isRunningScheduledWork = true
        await work()
        UserDefaults.standard.set(Date(), forKey: Preferences.lastBackgroundScanKey)
        isRunningScheduledWork = false
    }

    private func applySchedule() {
        scheduler?.invalidate()
        scheduler = nil
        guard scheduledScan, scheduledWork != nil else { return }
        let activity = NSBackgroundActivityScheduler(identifier: Preferences.schedulerIdentifier)
        activity.repeats = true
        activity.interval = Preferences.checkInterval
        activity.tolerance = Preferences.checkInterval / 4
        activity.qualityOfService = .utility
        activity.schedule { [weak self] completion in
            Task { @MainActor in
                await self?.runIfDue()
                completion(.finished)
            }
        }
        scheduler = activity
        Task { await runIfDue() }
    }
}
