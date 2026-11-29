import AberrantCore
import Foundation

/// The Permissions pane's state: the last read, and the requests that change it.
@MainActor
public final class PermissionsModel: ObservableObject {
    @Published public private(set) var snapshot = PermissionSnapshot()
    /// The one request in flight, from the click until the read after it.
    @Published public private(set) var requesting: Permission?
    /// The last request that could not run.
    @Published public private(set) var failedRequest: Permission?
    /// A helper grant arrived while agents were using a daemon that may still lack it.
    @Published public private(set) var agentsNeedRestart = false
    private let center: PermissionCenter
    private let open: (URL) -> Void
    private var reading: Task<Void, Never>?
    private var readAgain = false

    public init(center: PermissionCenter, open: @escaping (URL) -> Void) {
        self.center = center
        self.open = open
    }

    /// A call during a read waits for one more read, so its answer postdates the call.
    public func refresh() async {
        if reading == nil {
            reading = Task { await readUntilCurrent() }
        } else {
            readAgain = true
        }
        await reading?.value
    }

    public func request(_ permission: Permission) async {
        guard requesting == nil else { return }
        requesting = permission
        failedRequest = nil
        do {
            try await center.request(permission)
        } catch {
            failedRequest = permission
        }
        await refresh()
        requesting = nil
    }

    public func openSettings(_ permission: Permission) {
        open(permission.settingsURL)
    }

    private func readUntilCurrent() async {
        repeat {
            readAgain = false
            async let helper = center.helperStates()
            snapshot = snapshot.merging(await center.hostStates())
            let helperStates = await helper
            if helperStates.contains(where: { $0.value == .granted && snapshot[$0.key] == .missing }) {
                agentsNeedRestart = true
            }
            snapshot = snapshot.merging(helperStates)
            if agentsNeedRestart { agentsNeedRestart = await center.agentsAttached() }
        } while readAgain
        reading = nil
    }
}
