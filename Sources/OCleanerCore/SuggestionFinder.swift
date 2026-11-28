import Foundation

@MainActor
public enum SuggestionFinder {
    public static func findAll(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        safety: SafetyGuard,
        now: Date = Date()
    ) async -> [Suggestion] {
        let userFolders = SuggestionRules.folders(home: home, ["Downloads", "Desktop", "Documents", "Movies"])
        let recordingFolders = SuggestionRules.folders(home: home, ["Desktop", "Movies"])
        let downloads = SuggestionRules.folders(home: home, ["Downloads"])

        async let installers = SpotlightQuery.run(predicate: SuggestionRules.installersPredicate(), scopes: downloads)
        async let recordings = SpotlightQuery.run(predicate: SuggestionRules.screenRecordingsPredicate(now: now), scopes: recordingFolders)
        async let large = SpotlightQuery.run(predicate: SuggestionRules.largeFilesPredicate(), scopes: userFolders)
        async let old = SpotlightQuery.run(predicate: SuggestionRules.oldFilesPredicate(now: now), scopes: userFolders)
        async let dev = SpotlightQuery.run(
            predicate: SuggestionRules.devFoldersPredicate(),
            scopes: [home],
            timeout: SuggestionRules.devQueryTimeout
        )

        let installerHits = await installers
        let recordingHits = await recordings
        let largeHits = await large
        let oldHits = await old
        let devHits = await dev

        return await Task.detached(priority: .utility) {
            var seen = Set<String>()
            var collected: [Suggestion] = []
            func add(_ items: [Suggestion]) {
                for item in items where seen.insert(SafetyGuard.canonicalPath(item.url)).inserted {
                    collected.append(item)
                }
            }
            add(files(installerHits, kind: .installers, safety: safety, home: home))
            add(files(recordingHits, kind: .screenRecordings, safety: safety, home: home))
            add(files(largeHits, kind: .largeFiles, safety: safety, home: home))
            add(files(oldHits, kind: .oldFiles, safety: safety, home: home))
            add(SuggestionRules.iosBackups(home: home).filter { safety.canMoveToTrash($0.url) })
            add(devFolders(devHits, safety: safety, home: home, now: now))
            return collected
        }.value
    }

    nonisolated static func files(
        _ hits: [SpotlightHit],
        kind: SuggestionKind,
        safety: SafetyGuard,
        home: URL
    ) -> [Suggestion] {
        let fm = FileManager.default
        return hits
            .filter { hit in
                guard fm.fileExists(atPath: hit.url.path) else { return false }
                guard safety.canMoveToTrash(hit.url) else { return false }
                if hit.url.pathComponents.contains(where: { SuggestionRules.devFolderNames.contains($0) || $0 == ".git" }) {
                    return false
                }
                return !isInsidePackage(hit.url, home: home)
            }
            .sorted { $0.size > $1.size }
            .prefix(SuggestionRules.perKindLimit)
            .map { hit in
                let measured = SizeCalculator.measure(hit.url).bytes
                return Suggestion(
                    url: hit.url,
                    kind: kind,
                    bytes: measured > 0 ? measured : hit.size,
                    date: hit.lastUsed ?? hit.created,
                    detail: SuggestionRules.describe(hit, kind: kind)
                )
            }
    }

    nonisolated static func devFolders(_ hits: [SpotlightHit], safety: SafetyGuard, home: URL, now: Date) -> [Suggestion] {
        let cutoff = SuggestionRules.cutoff(days: SuggestionRules.idleProjectDays, from: now)
        var seen = Set<String>()
        var folders: [URL] = []
        for hit in hits {
            guard let folder = SuggestionRules.devFolder(for: hit.url),
                  !SuggestionRules.isNestedDevFolder(folder),
                  seen.insert(folder.path).inserted,
                  safety.canMoveToTrash(folder),
                  !folder.pathComponents.contains(where: { $0.hasSuffix(".app") }),
                  !isInsidePackage(folder, home: home) else { continue }
            folders.append(folder)
        }
        return folders
            .compactMap { folder -> Suggestion? in
                guard let touched = SuggestionRules.projectLastTouched(folder), touched < cutoff else { return nil }
                let project = folder.deletingLastPathComponent().lastPathComponent
                let tally = SizeCalculator.measure(folder)
                guard tally.bytes > 0 else { return nil }
                return Suggestion(
                    url: folder,
                    kind: .devFolders,
                    bytes: tally.bytes,
                    date: touched,
                    detail: "\(project), untouched since \(touched.formatted(date: .abbreviated, time: .omitted))"
                )
            }
            .sorted { $0.bytes > $1.bytes }
            .prefix(SuggestionRules.perKindLimit)
            .map { $0 }
    }

    nonisolated static func isInsidePackage(_ url: URL, home: URL) -> Bool {
        let homePath = SafetyGuard.canonicalDirectory(home)
        var current = url.deletingLastPathComponent()
        while current.path.count > homePath.count && current.path != "/" {
            if (try? current.resourceValues(forKeys: [.isPackageKey]).isPackage) == true { return true }
            current = current.deletingLastPathComponent()
        }
        return false
    }
}

public enum Trasher {
    public static func moveToTrash(_ suggestions: [Suggestion], safety: SafetyGuard, log: DeletionLog) async -> (moved: [Suggestion], failed: [String]) {
        var moved: [Suggestion] = []
        var failed: [String] = []
        for suggestion in suggestions {
            guard safety.canMoveToTrash(suggestion.url) else {
                failed.append("\(suggestion.displayPath): protected location")
                await log.record("refused", suggestion.url.path)
                continue
            }
            do {
                try FileManager.default.trashItem(at: suggestion.url, resultingItemURL: nil)
                moved.append(suggestion)
                await log.record("trashed", suggestion.url.path)
            } catch {
                failed.append("\(suggestion.displayPath): \(error.localizedDescription)")
                await log.record("failed", "\(suggestion.url.path): \(error.localizedDescription)")
            }
        }
        return (moved, failed)
    }
}
