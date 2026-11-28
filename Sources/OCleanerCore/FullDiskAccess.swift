import Foundation

public enum FullDiskAccess {
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    public static func isGranted(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let probe = home.appendingPathComponent(".Trash", isDirectory: true).path
        let descriptor = open(probe, O_RDONLY | O_DIRECTORY)
        if descriptor >= 0 {
            close(descriptor)
            guard let directory = opendir(probe) else { return errno != EPERM }
            defer { closedir(directory) }
            errno = 0
            if readdir(directory) == nil && errno == EPERM { return false }
            return true
        }
        return errno != EPERM
    }
}
