import AberrantCore
import AberrantUI
import Foundation
import Testing

@MainActor struct PermissionsModelTests {
    /// A helper whose reads and requests can be held open, so a test acts while one is in flight.
    actor Helper: HelperPermissionAccess {
        struct Refused: Error {}

        private(set) var reads = 0
        private(set) var requests = 0
        var accessibility = false
        var needsRestart = false
        var refusesRequests = false
        private var holdsReads = false
        private var holdsRequests = false
        private var held: [CheckedContinuation<Void, Never>] = []

        func grants() async throws -> HelperGrants {
            reads += 1
            // The answer is what macOS said when the read began.
            let answer = HelperGrants(accessibility: accessibility, screenRecording: false)
            if holdsReads { await withCheckedContinuation { held.append($0) } }
            return answer
        }

        func requestGrant(_ permission: HelperPermission) async throws {
            requests += 1
            if holdsRequests { await withCheckedContinuation { held.append($0) } }
            if refusesRequests { throw Refused() }
        }

        func helperNeedsRestart() -> Bool { needsRestart }

        func set(accessibility: Bool? = nil, needsRestart: Bool? = nil, refusesRequests: Bool? = nil) {
            self.accessibility = accessibility ?? self.accessibility
            self.needsRestart = needsRestart ?? self.needsRestart
            self.refusesRequests = refusesRequests ?? self.refusesRequests
        }

        func hold(reads: Bool = false, requests: Bool = false) {
            holdsReads = reads
            holdsRequests = requests
        }

        var waiting: Int { held.count }

        func releaseAll() {
            holdsReads = false
            holdsRequests = false
            held.forEach { $0.resume() }
            held = []
        }

        /// Returns once `count` calls are held.
        func untilWaiting(_ count: Int) async throws {
            for _ in 0..<5_000 where held.count < count { try await Task.sleep(for: .milliseconds(1)) }
            try #require(held.count >= count)
        }
    }

    struct Host: HostPermissionAccess {
        func state(of permission: HostPermission) -> PermissionState { .granted }
        func request(_ permission: HostPermission) {}
    }

    static func model(_ helper: Helper) -> PermissionsModel {
        PermissionsModel(center: PermissionCenter(helper: helper, host: Host())) { _ in }
    }

    @available(macOS 26.0, *)
    @Test func aRefreshDuringAReadGetsAnAnswerFromAfterIt() async throws {
        let helper = Helper()
        let model = Self.model(helper)
        await helper.hold(reads: true)
        let first = Task { await model.refresh() }
        try await helper.untilWaiting(1)

        // The grant lands after the first read asked; the activation that follows must not settle for that answer.
        await helper.set(accessibility: true)
        // Runs the second call up to its first suspension, so it is registered while the first read is held.
        let second = Task.immediate { await model.refresh() }
        await helper.releaseAll()
        await first.value
        await second.value

        #expect(model.snapshot[.helper(.accessibility)] == .granted)
        #expect(await helper.reads == 2)
    }

    @Test func hostRowsShowWhileTheHelperIsStillBeingRead() async throws {
        let helper = Helper()
        let model = Self.model(helper)
        await helper.hold(reads: true)
        let refresh = Task { await model.refresh() }
        try await helper.untilWaiting(1)
        for _ in 0..<5_000 where model.snapshot[.host(.notifications)] == nil { try await Task.sleep(for: .milliseconds(1)) }

        #expect(model.snapshot[.host(.notifications)] == .granted)
        #expect(model.snapshot[.helper(.accessibility)] == nil)
        await helper.releaseAll()
        await refresh.value
        #expect(model.snapshot[.helper(.accessibility)] == .missing)
    }

    @Test func oneRequestRunsAtATimeAndIsFollowedByARead() async throws {
        let helper = Helper()
        let model = Self.model(helper)
        await model.refresh()
        await helper.hold(requests: true)
        let first = Task { await model.request(.helper(.accessibility)) }
        try await helper.untilWaiting(1)

        #expect(model.requesting == .helper(.accessibility))
        await model.request(.helper(.accessibility))
        #expect(await helper.requests == 1)

        await helper.set(accessibility: true)
        await helper.releaseAll()
        await first.value
        #expect(model.requesting == nil)
        #expect(model.snapshot[.helper(.accessibility)] == .granted)
    }

    @Test func aRequestThatCannotRunIsShownOnItsRow() async {
        let helper = Helper()
        await helper.set(refusesRequests: true)
        let model = Self.model(helper)
        await model.request(.helper(.accessibility))
        #expect(model.failedRequest == .helper(.accessibility))
        #expect(model.requesting == nil)

        await helper.set(refusesRequests: false)
        await model.request(.helper(.accessibility))
        #expect(model.failedRequest == nil)
    }

    @Test func theRestartNoteFollowsTheServingDaemonAfterEachRead() async {
        let helper = Helper()
        let model = Self.model(helper)
        await model.refresh()
        #expect(!model.agentsNeedRestart)

        await helper.set(accessibility: true, needsRestart: true)
        await model.refresh()
        #expect(model.agentsNeedRestart)

        await helper.set(needsRestart: false)
        await model.refresh()
        #expect(!model.agentsNeedRestart)
    }

    @Test func aRequestThatLeavesItsRowMissingAsksTheUserToFinishInSystemSettings() async {
        let helper = Helper()
        let model = Self.model(helper)
        await model.request(.helper(.accessibility))
        #expect(model.snapshot[.helper(.accessibility)] == .missing)
        #expect(model.unfinishedRequest == .helper(.accessibility))

        await helper.set(accessibility: true)
        await model.refresh()
        #expect(model.unfinishedRequest == nil)
    }
}
