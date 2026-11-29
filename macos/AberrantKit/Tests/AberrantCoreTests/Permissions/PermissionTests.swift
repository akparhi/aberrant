import Foundation
import AberrantCore
import Testing

@Suite("Permissions.Snapshot") struct Permissions_Snapshot {
    static let everyPermission = HelperPermission.allCases.map(Permission.helper) + HostPermission.allCases.map(Permission.host)

    @Test func eachPermissionOpensItsOwnSystemSettingsPane() {
        let urls = Self.everyPermission.map(\.settingsURL)
        #expect(Set(urls).count == urls.count)
        #expect(urls.allSatisfy { $0.scheme == "x-apple.systempreferences" })
    }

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
        #expect(snapshot[.helper(.accessibility)] == .unknown)
        #expect(!snapshot.canRequest(.helper(.accessibility)))
    }
}

@Suite("Permissions.Center") struct Permissions_Center {
    actor Helper: HelperPermissionAccess {
        let answer: Result<HelperGrants, CocoaError>
        private(set) var requests = 0

        init(_ answer: Result<HelperGrants, CocoaError>) { self.answer = answer }

        func grants() throws -> HelperGrants { try answer.get() }
        func requestGrant() { requests += 1 }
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
        #expect(await center.snapshot() == PermissionSnapshot([
            .helper(.accessibility): .granted, .helper(.screenRecording): .missing,
            .host(.notifications): .granted, .host(.fullDiskAccess): .missing,
        ]))
    }

    @Test func anUnreadableHelperLeavesItsRowsUnknownAndTheHostRowsRead() async {
        let center = PermissionCenter(helper: Helper(.failure(CocoaError(.fileNoSuchFile))), host: Host())
        let snapshot = await center.snapshot()
        #expect(snapshot[.helper(.accessibility)] == .unknown)
        #expect(snapshot[.helper(.screenRecording)] == .unknown)
        #expect(snapshot[.host(.notifications)] == .granted)
    }

    @Test func requestsGoToTheProcessThatHoldsThePermission() async {
        let helper = Helper(.success(HelperGrants(accessibility: false, screenRecording: false)))
        let host = Host()
        let center = PermissionCenter(helper: helper, host: host)
        await center.request(.helper(.screenRecording))
        await center.request(.host(.notifications))
        #expect(await helper.requests == 1)
        #expect(await host.requested == [.notifications])
    }
}
