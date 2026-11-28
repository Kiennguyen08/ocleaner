import AppKit
import OCleanerCore
import SwiftUI

enum PanelTab: String, CaseIterable {
    case clean = "Clean"
    case review = "Review"
}

struct PanelView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var suggestions: SuggestionsModel
    @EnvironmentObject private var preferences: Preferences
    @State private var tab: PanelTab = .clean

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderView(tab: tab)
            Picker("", selection: $tab) {
                ForEach(PanelTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .disabled(model.stage != .browsing || suggestions.stage != .browsing)
            Divider()
            switch tab {
            case .clean:
                switch model.stage {
                case .browsing:
                    if !preferences.hasFullDiskAccess {
                        FullDiskAccessBanner()
                        Divider()
                    }
                    BrowseView()
                case .confirming:
                    ConfirmView()
                case .cleaning:
                    CleaningView()
                case .report:
                    ReportView()
                }
            case .review:
                SuggestionsView()
            }
        }
        .frame(width: 380)
        .onAppear(perform: panelOpened)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            panelOpened()
        }
    }

    private func panelOpened() {
        preferences.refresh()
        model.panelOpened()
        suggestions.loadIfStale()
    }
}

struct HeaderView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var suggestions: SuggestionsModel
    let tab: PanelTab

    private var busy: Bool {
        tab == .clean ? model.isScanning : suggestions.isLoading
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("OCleaner").font(.headline)
                if let free = model.freeSpace {
                    Text("\(ByteFormat.string(free)) available")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if model.needsAttention {
                    Text("\(ByteFormat.string(model.reclaimableBytes)) can be cleaned")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    if tab == .clean {
                        model.scan(refreshTools: true)
                    } else {
                        suggestions.load()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Rescan")
                .disabled(tab == .clean ? model.stage != .browsing : suggestions.stage != .browsing)
            }
        }
        .padding(12)
    }
}

struct BrowseView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(ScanGroup.allCases, id: \.self) { group in
                        let rows = model.results(in: group)
                        if !rows.isEmpty {
                            GroupSection(group: group, rows: rows)
                        }
                    }
                    if model.results.isEmpty {
                        Text(model.isScanning ? "Scanning…" : "Nothing scanned yet.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: 420)
            Divider()
            FooterView()
        }
    }
}

struct GroupSection: View {
    @EnvironmentObject private var model: AppModel
    let group: ScanGroup
    let rows: [ScanResult]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(group.title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ByteFormat.string(rows.reduce(0) { $0 + $1.bytes }))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                ResultRow(result: row)
            }
        }
    }
}

struct ResultRow: View {
    @EnvironmentObject private var model: AppModel
    let result: ScanResult

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Toggle(isOn: model.binding(for: result.id)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(result.target.title)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(result.accessDenied ? Color.orange : Color.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .disabled(!model.isCleanable(result))
            Spacer()
            Text(result.target.sizeIsUpperBound ? "up to \(ByteFormat.string(result.bytes))" : ByteFormat.string(result.bytes))
                .monospacedDigit()
                .foregroundStyle(result.bytes > 0 ? .primary : .secondary)
        }
    }

    private var detail: String {
        if result.accessDenied { return "Needs Full Disk Access" }
        if case .command(let tool, let arguments) = result.target.method {
            return ([tool] + arguments).joined(separator: " ")
        }
        if result.fileCount == 0 { return "Empty" }
        return "\(result.fileCount.formatted()) files"
    }
}

struct FullDiskAccessBanner: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Full Disk Access is off", systemImage: "lock.shield")
                .font(.callout.weight(.semibold))
            Text("OCleaner can't read the Trash, iOS backups or some caches without it. Turn on OCleaner in Privacy & Security › Full Disk Access, then check again. If it's already on, relaunch OCleaner so macOS applies it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Open Settings") { preferences.openFullDiskAccessSettings() }
                Button("Check again") {
                    preferences.refresh()
                    if preferences.hasFullDiskAccess { model.scan() }
                }
                Button("Relaunch") { preferences.relaunch() }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08))
    }
}

struct FooterView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = preferences.loginItemError {
                Text("Launch at login failed: \(error)")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.snapshotCount > 0 {
                Text("\(model.snapshotCount) Time Machine local snapshot(s) may hold deleted space until they expire.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Menu {
                    Toggle("Launch at login", isOn: Binding(
                        get: { preferences.launchAtLogin },
                        set: { preferences.setLaunchAtLogin($0) }
                    ))
                    Toggle("Scan in the background daily", isOn: Binding(
                        get: { preferences.scheduledScan },
                        set: { preferences.setScheduledScan($0) }
                    ))
                    if preferences.launchAtLoginNeedsApproval {
                        Button("Approve in Login Items…") { preferences.openLoginItemsSettings() }
                    }
                    if !preferences.hasFullDiskAccess {
                        Button("Grant Full Disk Access…") { preferences.openFullDiskAccessSettings() }
                    }
                    Divider()
                    Button("Show deletion log") { model.revealLog() }
                    Divider()
                    Button("Quit OCleaner") { NSApplication.shared.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                Spacer()
                Text("Selected \(model.selectedSummary)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Clean…") { model.requestClean() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.cleanableSelection.isEmpty || model.isScanning)
            }
        }
        .padding(12)
    }
}

extension AppModel {
    var selectedSummary: String {
        let exact = ByteFormat.string(selectedBytes)
        guard selectedUpperBoundBytes > 0 else { return exact }
        return "\(exact) + up to \(ByteFormat.string(selectedUpperBoundBytes))"
    }
}

struct ConfirmView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Clean \(model.selectedSummary)?")
                .font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) {
                ForEach(model.cleanableSelection) { row in
                    HStack {
                        Text(row.target.title)
                        Spacer()
                        Text(row.target.sizeIsUpperBound ? "up to \(ByteFormat.string(row.bytes))" : ByteFormat.string(row.bytes))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }
            ForEach(model.confirmationNotes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("These files are regenerable and are deleted permanently. Caches of running apps and system services are skipped.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelClean() }
                    .keyboardShortcut(.cancelAction)
                Button("Clean") { model.confirmClean() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
    }
}

struct CleaningView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Cleaning \(model.cleaningTitle)…")
            Spacer()
        }
        .padding(16)
    }
}

struct ReportView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let report = model.report {
                Text("Freed \(ByteFormat.string(report.freedBytes))")
                    .font(.title3.weight(.semibold))
                ForEach(report.failures, id: \.self) { failure in
                    Label(failure, systemImage: "xmark.octagon")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Caches grow back as you use your apps, so later cleans usually free less than the first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Done") { model.finishReport() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
    }
}
