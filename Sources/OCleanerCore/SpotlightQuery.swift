import Foundation

@MainActor
public final class SpotlightQuery {
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?
    private var continuation: CheckedContinuation<[SpotlightHit], Never>?
    private var timeoutTask: Task<Void, Never>?

    public init() {}

    public static func run(
        predicate: NSPredicate,
        scopes: [Any],
        timeout: TimeInterval = 30
    ) async -> [SpotlightHit] {
        let runner = SpotlightQuery()
        return await runner.start(predicate: predicate, scopes: scopes, timeout: timeout)
    }

    private func start(predicate: NSPredicate, scopes: [Any], timeout: TimeInterval) async -> [SpotlightHit] {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let query = NSMetadataQuery()
            query.predicate = predicate
            query.searchScopes = scopes
            self.query = query
            observer = NotificationCenter.default.addObserver(
                forName: .NSMetadataQueryDidFinishGathering,
                object: query,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.finish() }
            }
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self?.finish()
            }
            if !query.start() { finish() }
        }
    }

    private func finish() {
        guard let continuation else { return }
        self.continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        var hits: [SpotlightHit] = []
        if let query {
            query.disableUpdates()
            query.stop()
            hits.reserveCapacity(query.resultCount)
            for index in 0..<query.resultCount {
                guard let item = query.result(at: index) as? NSMetadataItem,
                      let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
                let size = (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value ?? 0
                hits.append(SpotlightHit(
                    url: URL(fileURLWithPath: path),
                    size: size,
                    lastUsed: item.value(forAttribute: "kMDItemLastUsedDate") as? Date,
                    created: item.value(forAttribute: NSMetadataItemFSCreationDateKey) as? Date,
                    modified: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
                ))
            }
        }
        query = nil
        continuation.resume(returning: hits)
    }
}
