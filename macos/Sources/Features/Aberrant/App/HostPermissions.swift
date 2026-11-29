import AppKit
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
            case .denied, .notDetermined: .missing
            @unknown default: .unknown
            }
        case .fullDiskAccess:
            Self.fullDiskAccess()
        }
    }

    func request(_ permission: HostPermission) async {
        switch permission {
        case .notifications:
            let center = UNUserNotificationCenter.current()
            // macOS asks only once; after an answer, the switch lives in System Settings.
            guard await center.notificationSettings().authorizationStatus == .notDetermined else {
                await MainActor.run { _ = NSWorkspace.shared.open(Permission.host(.notifications).settingsURL) }
                return
            }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        case .fullDiskAccess:
            break
        }
    }

    /// macOS has no Full Disk Access API. The TCC database is readable only with it, and opening it never prompts.
    private static func fullDiskAccess() -> PermissionState {
        let user = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path
        for path in [user, "/Library/Application Support/com.apple.TCC/TCC.db"] {
            let fd = open(path, O_RDONLY)
            if fd >= 0 {
                close(fd)
                return .granted
            }
            if errno == EPERM || errno == EACCES { return .missing }
        }
        return .unknown
    }
}
