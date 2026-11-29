import AberrantCore
import AberrantUI
import Foundation
import Testing

@MainActor struct PermissionsModelTests {
    actor Helper: HelperPermissionAccess {
        private(set) var reads = 0
        private var accessibility = false

        func grants() async throws -> HelperGrants {
            reads += 1
            await Task.yield()
            return HelperGrants(accessibility: accessibility, screenRecording: false)
        }

        func requestGrant() { accessibility = true }
    }

    struct Host: HostPermissionAccess {
        func state(of permission: HostPermission) -> PermissionState { .granted }
        func request(_ permission: HostPermission) {}
    }

    @Test func overlappingRefreshesShareOneRead() async {
        let helper = Helper()
        let model = PermissionsModel(center: PermissionCenter(helper: helper, host: Host())) { _ in }
        #expect(model.snapshot == nil)
        async let first: Void = model.refresh()
        async let second: Void = model.refresh()
        _ = await (first, second)
        #expect(await helper.reads == 1)
        #expect(model.snapshot?[.helper(.accessibility)] == .missing)
    }

    @Test func aRequestIsFollowedByAReadThatSeesItsAnswer() async {
        let model = PermissionsModel(center: PermissionCenter(helper: Helper(), host: Host())) { _ in }
        await model.refresh()
        await model.request(.helper(.accessibility))
        #expect(model.snapshot?[.helper(.accessibility)] == .granted)
    }

    @Test func openSettingsOpensThePermissionsOwnPane() {
        var opened: [URL] = []
        let model = PermissionsModel(center: PermissionCenter(helper: Helper(), host: Host())) { opened.append($0) }
        model.openSettings(.host(.fullDiskAccess))
        #expect(opened == [Permission.host(.fullDiskAccess).settingsURL])
    }
}
