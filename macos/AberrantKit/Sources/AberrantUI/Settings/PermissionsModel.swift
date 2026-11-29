import AberrantCore
import Foundation

/// The Permissions pane's state: the last snapshot, and the reads and requests that replace it.
@MainActor
public final class PermissionsModel: ObservableObject {
    /// Nil until the first read finishes.
    @Published public private(set) var snapshot: PermissionSnapshot?
    private let center: PermissionCenter
    private let open: (URL) -> Void
    private var reading: Task<Void, Never>?

    public init(center: PermissionCenter, open: @escaping (URL) -> Void) {
        self.center = center
        self.open = open
    }

    /// Joins a read already in flight, because a read can start the helper's daemon.
    public func refresh() async {
        if let reading { return await reading.value }
        let task = Task { snapshot = await center.snapshot() }
        reading = task
        await task.value
        reading = nil
    }

    public func request(_ permission: Permission) async {
        await center.request(permission)
        // A read that began before the request can predate its answer.
        await reading?.value
        await refresh()
    }

    public func openSettings(_ permission: Permission) {
        open(permission.settingsURL)
    }
}
