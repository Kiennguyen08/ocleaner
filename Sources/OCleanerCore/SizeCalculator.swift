import Foundation

public struct SizeTally: Sendable, Equatable {
    public var bytes: Int64
    public var files: Int

    public init(bytes: Int64 = 0, files: Int = 0) {
        self.bytes = bytes
        self.files = files
    }

    public static func + (lhs: SizeTally, rhs: SizeTally) -> SizeTally {
        SizeTally(bytes: lhs.bytes + rhs.bytes, files: lhs.files + rhs.files)
    }
}

public enum SizeCalculator {
    static let keys: [URLResourceKey] = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey
    ]

    public static func measure(_ url: URL) -> SizeTally {
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return SizeTally() }
        if values.isSymbolicLink == true { return SizeTally(bytes: 0, files: 1) }
        if values.isDirectory != true { return SizeTally(bytes: allocated(values), files: 1) }

        var tally = SizeTally()
        let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        )
        while let child = enumerator?.nextObject() as? URL {
            guard let childValues = try? child.resourceValues(forKeys: Set(keys)) else { continue }
            if childValues.isRegularFile == true {
                tally.bytes += allocated(childValues)
                tally.files += 1
            }
        }
        return tally
    }

    public static func measure(_ urls: [URL]) -> SizeTally {
        urls.reduce(SizeTally()) { $0 + measure($1) }
    }

    private static func allocated(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }
}
