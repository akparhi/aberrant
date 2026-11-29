import Darwin
import UserNotifications
import AberrantCore

/// Aberrant's own grants, read and requested through the system frameworks.
struct HostPermissions: HostPermissionAccess {
    func state(of permission: HostPermission) async -> PermissionState {
        switch permission {
        case .notifications:
            switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .authorized, .provisional, .ephemeral: .granted
            case .notDetermined: .missing
            case .denied: .denied
            @unknown default: .unknown
            }
        case .fullDiskAccess:
            Self.fullDiskAccess()
        }
    }

    func request(_ permission: HostPermission) async throws {
        switch permission {
        case .notifications:
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        case .fullDiskAccess:
            break
        }
    }

    /// macOS has no Full Disk Access API. Both TCC databases open only with it; a refusal from one alone can be an
    /// ordinary file permission, so only a refusal from both counts as missing.
    private static func fullDiskAccess() -> PermissionState {
        let user = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path
        var refusals = 0
        for path in [user, "/Library/Application Support/com.apple.TCC/TCC.db"] {
            // Non-blocking, so a FIFO planted at the path cannot hang Settings.
            let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            if fd < 0 {
                if errno == EPERM || errno == EACCES { refusals += 1 }
                continue
            }
            var info = stat()
            let isDatabase = fstat(fd, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
            close(fd)
            if isDatabase { return .granted }
        }
        return refusals == 2 ? .missing : .unknown
    }
}
