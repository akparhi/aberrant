import Foundation
import AberrantCore
import Testing

@Suite("Permissions.Snapshot") struct Permissions_Snapshot {
    @Test func screenRecordingWaitsForAccessibilityBecauseTheHelperAsksInThatOrder() {
        let neither = PermissionSnapshot([.helper(.accessibility): .missing, .helper(.screenRecording): .missing])
        #expect(neither.canRequest(.helper(.accessibility)))
        #expect(!neither.canRequest(.helper(.screenRecording)))

        let accessibilityOnly = PermissionSnapshot([.helper(.accessibility): .granted, .helper(.screenRecording): .missing])
        #expect(!accessibilityOnly.canRequest(.helper(.accessibility)))
        #expect(accessibilityOnly.canRequest(.helper(.screenRecording)))
    }

    @Test func onlyAMissingPermissionWithAPromptCanBeRequested() {
        let snapshot = PermissionSnapshot([.host(.notifications): .missing, .host(.fullDiskAccess): .missing])
        #expect(snapshot.canRequest(.host(.notifications)))
        #expect(!snapshot.canRequest(.host(.fullDiskAccess)))
        #expect(snapshot[.helper(.accessibility)] == nil)
        #expect(!snapshot.canRequest(.helper(.accessibility)))
        #expect(!PermissionSnapshot([.host(.notifications): .denied]).canRequest(.host(.notifications)))
    }
}

@Suite("Permissions.Center") struct Permissions_Center {
    actor Helper: HelperPermissionAccess {
        let answer: Result<HelperGrants, CocoaError>
        private(set) var requests: [HelperPermission] = []

        init(_ answer: Result<HelperGrants, CocoaError>) { self.answer = answer }

        func grants() throws -> HelperGrants { try answer.get() }
        func requestGrant(_ permission: HelperPermission) { requests.append(permission) }
        func helperNeedsRestart() -> Bool { false }
    }

    actor Host: HostPermissionAccess {
        private(set) var requested: [HostPermission] = []

        func state(of permission: HostPermission) -> PermissionState {
            permission == .notifications ? .granted : .missing
        }

        func request(_ permission: HostPermission) { requested.append(permission) }
    }

    @Test func oneHelperReadFillsBothHelperRows() async {
        let center = PermissionCenter(helper: Helper(.success(HelperGrants(accessibility: true, screenRecording: false))), host: Host())
        #expect(await center.helperStates() == [.helper(.accessibility): .granted, .helper(.screenRecording): .missing])
        #expect(await center.hostStates() == [.host(.notifications): .granted, .host(.fullDiskAccess): .missing])
    }

    @Test func anUnreadableHelperLeavesItsRowsUnknown() async {
        let center = PermissionCenter(helper: Helper(.failure(CocoaError(.fileNoSuchFile))), host: Host())
        #expect(await center.helperStates() == [.helper(.accessibility): .unknown, .helper(.screenRecording): .unknown])
    }

    @Test func requestsGoToTheProcessThatHoldsThePermission() async throws {
        let helper = Helper(.success(HelperGrants(accessibility: false, screenRecording: false)))
        let host = Host()
        let center = PermissionCenter(helper: helper, host: host)
        try await center.request(.helper(.screenRecording))
        try await center.request(.host(.notifications))
        #expect(await helper.requests == [.screenRecording])
        #expect(await host.requested == [.notifications])
    }
}
