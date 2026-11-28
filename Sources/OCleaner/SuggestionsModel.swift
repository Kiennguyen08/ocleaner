import AppKit
import OCleanerCore
import SwiftUI

@MainActor
final class SuggestionsModel: ObservableObject {
    enum Stage: Equatable {
        case browsing
        case confirming
        case moving
    }

    @Published private(set) var suggestions: [Suggestion] = []
    @Published var selection: Set<String> = []
    @Published private(set) var isLoading = false
    @Published var stage: Stage = .browsing
    @Published private(set) var message: String?
    @Published private(set) var failures: [String] = []

    private var lastLoad: Date?
    private var confirmStartedAt: Date?
    var onTrashed: (() -> Void)?
    private let safety: SafetyGuard
    private let log: DeletionLog

    init(safety: SafetyGuard, log: DeletionLog) {
        self.safety = safety
        self.log = log
    }

    var selectedItems: [Suggestion] {
        suggestions.filter { selection.contains($0.id) }
    }

    var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.bytes }
    }

    func items(of kind: SuggestionKind) -> [Suggestion] {
        suggestions.filter { $0.kind == kind }
    }

    func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { self.selection.contains(id) },
            set: { isOn in
                if isOn { self.selection.insert(id) } else { self.selection.remove(id) }
            }
        )
    }

    func loadIfStale() {
        if stage == .confirming, let confirmStartedAt, Date().timeIntervalSince(confirmStartedAt) > 60 {
            stage = .browsing
        }
        if let lastLoad, Date().timeIntervalSince(lastLoad) < 300 { return }
        load()
    }

    func load() {
        guard !isLoading, stage == .browsing else { return }
        isLoading = true
        Task {
            let found = await SuggestionFinder.findAll(safety: safety)
                .filter { FileManager.default.fileExists(atPath: $0.url.path) }
            suggestions = found
            let ids = Set(found.map(\.id))
            selection = selection.intersection(ids)
            lastLoad = Date()
            isLoading = false
        }
    }

    func reveal(_ suggestion: Suggestion) {
        NSWorkspace.shared.activateFileViewerSelecting([suggestion.url])
    }

    func requestTrash() {
        guard !selectedItems.isEmpty, !isLoading else { return }
        confirmStartedAt = Date()
        message = nil
        failures = []
        stage = .confirming
    }

    func cancelTrash() {
        stage = .browsing
    }

    func confirmTrash() {
        let chosen = selectedItems.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !chosen.isEmpty, !isLoading else {
            stage = .browsing
            return
        }
        stage = .moving
        Task {
            let safety = self.safety
            let log = self.log
            let result = await Task.detached(priority: .userInitiated) {
                await Trasher.moveToTrash(chosen, safety: safety, log: log)
            }.value
            let movedIDs = Set(result.moved.map(\.id))
            suggestions.removeAll { movedIDs.contains($0.id) }
            selection.subtract(movedIDs)
            let bytes = result.moved.reduce(Int64(0)) { $0 + $1.bytes }
            message = result.moved.isEmpty
                ? nil
                : "Moved \(result.moved.count) item(s), \(ByteFormat.string(bytes)), to the Trash. Empty the Trash to free the space."
            failures = result.failed
            stage = .browsing
            if !result.moved.isEmpty { onTrashed?() }
        }
    }

    func dismissMessage() {
        message = nil
        failures = []
    }
}
