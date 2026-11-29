import Foundation

/// A macOS permission Settings shows, keyed by the process that holds it: macOS attaches a grant only to the process
/// that asked, so a helper grant and a host grant with the same name are different permissions.
public enum Permission: Hashable, Sendable {
    /// Held by Aberrant Computer Use, which LaunchServices launches as its own app.
    case helper(HelperPermission)
    /// Held by Aberrant itself.
    case host(HostPermission)

    public var settingsURL: URL {
        let pane = switch self {
        case .helper(.accessibility): "com.apple.preference.security?Privacy_Accessibility"
        case .helper(.screenRecording): "com.apple.preference.security?Privacy_ScreenCapture"
        case .host(.notifications): "com.apple.Notifications-Settings.extension"
        case .host(.fullDiskAccess): "com.apple.preference.security?Privacy_AllFiles"
        }
        return URL(string: "x-apple.systempreferences:\(pane)")!
    }

    /// False when macOS has no API to request the permission, so System Settings is the only way to grant it.
    public var canPrompt: Bool {
        switch self {
        case .helper, .host(.notifications): true
        case .host(.fullDiskAccess): false
        }
    }
}

/// In the order the helper requests them: it asks for Screen Recording only once Accessibility is on.
public enum HelperPermission: CaseIterable, Sendable {
    case accessibility
    case screenRecording
}

public enum HostPermission: CaseIterable, Sendable {
    case notifications
    case fullDiskAccess
}

public enum PermissionState: Equatable, Sendable {
    case granted
    /// Not granted, and the holder can still ask macOS for it.
    case missing
    /// Refused once already; only System Settings can change it now.
    case denied
    /// The holder could not be read, for example because the helper is not installed or did not answer.
    case unknown
}

public struct PermissionSnapshot: Equatable, Sendable {
    private let states: [Permission: PermissionState]

    public init(_ states: [Permission: PermissionState] = [:]) {
        self.states = states
    }

    /// Nil until the permission's holder has been read.
    public subscript(_ permission: Permission) -> PermissionState? {
        states[permission]
    }

    public func merging(_ newer: [Permission: PermissionState]) -> PermissionSnapshot {
        PermissionSnapshot(states.merging(newer) { $1 })
    }

    /// True when a request for `permission` would raise a macOS dialog for it now.
    public func canRequest(_ permission: Permission) -> Bool {
        guard self[permission] == .missing, permission.canPrompt else { return false }
        guard case let .helper(requested) = permission else { return true }
        return HelperPermission.allCases.prefix { $0 != requested }.allSatisfy { self[.helper($0)] == .granted }
    }
}
