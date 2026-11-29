/// The helper side of Settings › Permissions. `ComputerUseRuntime` implements it.
public protocol HelperPermissionAccess: Sendable {
    /// Reads the helper's grants from a fresh helper instance. Never prompts and never touches the serving daemon.
    func grants() async throws -> HelperGrants
    /// Runs the helper once so it raises the macOS dialog for `permission`, returning after that run exits. Asks
    /// nothing when `permission` is not the helper's first missing grant, because the helper asks in that order.
    func requestGrant(_ permission: HelperPermission) async throws
    /// True while the serving daemon may lack a grant: it was serving when a read first showed the grant, or it
    /// runs a build since replaced. It serves the agents using it until the next agent after them replaces it.
    func helperNeedsRestart() async -> Bool
}

/// The host side of Settings › Permissions, implemented in the app target over the system frameworks.
public protocol HostPermissionAccess: Sendable {
    func state(of permission: HostPermission) async -> PermissionState
    /// Raises the system prompt. Never called for a permission whose `canPrompt` is false.
    func request(_ permission: HostPermission) async throws
}

/// Routes each permission to the process that holds it.
public struct PermissionCenter: Sendable {
    private let helper: any HelperPermissionAccess
    private let host: any HostPermissionAccess

    public init(helper: any HelperPermissionAccess, host: any HostPermissionAccess) {
        self.helper = helper
        self.host = host
    }

    public func hostStates() async -> [Permission: PermissionState] {
        var states: [Permission: PermissionState] = [:]
        for permission in HostPermission.allCases {
            states[.host(permission)] = await host.state(of: permission)
        }
        return states
    }

    /// One helper read serves every helper row. A failed read makes them `.unknown`.
    public func helperStates() async -> [Permission: PermissionState] {
        let grants = try? await helper.grants()
        var states: [Permission: PermissionState] = [:]
        for permission in HelperPermission.allCases {
            states[.helper(permission)] = grants.map { $0[permission] ? .granted : .missing } ?? .unknown
        }
        return states
    }

    public func helperNeedsRestart() async -> Bool {
        await helper.helperNeedsRestart()
    }

    public func request(_ permission: Permission) async throws {
        switch permission {
        case let .helper(permission): try await helper.requestGrant(permission)
        case let .host(permission): try await host.request(permission)
        }
    }
}
