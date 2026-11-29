/// The helper side of Settings › Permissions. `ComputerUseRuntime` implements it.
public protocol HelperPermissionAccess: Sendable {
    /// Reads the helper's grants from its daemon, starting the daemon if needed. Never prompts.
    func grants() async throws -> HelperGrants
    /// Runs the helper once so it raises the macOS dialog for its first missing grant, in `HelperPermission` order.
    func requestGrant() async throws
}

/// The host side of Settings › Permissions, implemented in the app target over the system frameworks.
public protocol HostPermissionAccess: Sendable {
    func state(of permission: HostPermission) async -> PermissionState
    /// Raises the system prompt, or opens System Settings once macOS no longer prompts. Never called for a
    /// permission whose `canPrompt` is false.
    func request(_ permission: HostPermission) async
}

/// Routes each permission to the process that holds it.
public struct PermissionCenter: Sendable {
    private let helper: any HelperPermissionAccess
    private let host: any HostPermissionAccess

    public init(helper: any HelperPermissionAccess, host: any HostPermissionAccess) {
        self.helper = helper
        self.host = host
    }

    /// One helper read serves every helper row. A failed read makes them `.unknown` and leaves the host rows alone.
    public func snapshot() async -> PermissionSnapshot {
        async let helperGrants = try? helper.grants()
        var states: [Permission: PermissionState] = [:]
        for permission in HostPermission.allCases {
            states[.host(permission)] = await host.state(of: permission)
        }
        let grants = await helperGrants
        for permission in HelperPermission.allCases {
            states[.helper(permission)] = grants.map { $0[permission] ? .granted : .missing } ?? .unknown
        }
        return PermissionSnapshot(states)
    }

    /// A failed request leaves the grant as it was, which the next snapshot shows.
    public func request(_ permission: Permission) async {
        switch permission {
        case .helper: try? await helper.requestGrant()
        case let .host(permission): await host.request(permission)
        }
    }
}
