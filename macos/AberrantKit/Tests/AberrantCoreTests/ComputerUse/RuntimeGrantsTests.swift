import Foundation
import AberrantCore
import Testing

@Suite("ComputerUse.RuntimeGrants") struct ComputerUse_RuntimeGrants {
    typealias StubHelper = ComputerUse_Runtime.StubHelper

    static func output(accessibility: Bool, screenRecording: Bool) -> Data {
        Data(#"{"accessibility":\#(accessibility),"screen_recording":\#(screenRecording),"source":{"responsible_bundle_id":"dev.aberrant.test.helper"}}"#.utf8)
    }

    /// An installed helper bundle, which the runtime reads for the id it expects macOS to report.
    static func installedHelper() throws -> CuaPaths {
        let applications = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let contents = applications.appendingPathComponent("Aberrant Computer Use.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "dev.aberrant.test.helper", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return CuaPaths(applicationsDirectory: applications, temporaryDirectory: URL(fileURLWithPath: "/private/var/tmp"), userID: 501)
    }

    static func runtime(_ paths: CuaPaths, _ helper: StubHelper) -> ComputerUseRuntime {
        let clock = ComputerUse_Runtime.ManualClock()
        return ComputerUseRuntime(paths: paths, launcher: helper, now: { clock.now }, sleep: clock.sleep)
    }

    /// What a fresh read does: clear a stale reader, open a new one, ask it, and stop it.
    static func freshRead(_ paths: CuaPaths) -> [StubHelper.Event] {
        let reader = HelperLaunch(bundle: paths.helperBundle, arguments: ["serve", "--socket", paths.grantsSocket.path, "--no-permissions-gate"])
        let check = HelperCommand(
            executable: paths.executable,
            arguments: ["call", "check_permissions", #"{"prompt":false}"#, "--socket", paths.grantsSocket.path]
        )
        return [.stop(paths.grantsSocket), .start(reader, socket: paths.grantsSocket), .run(check), .stop(paths.grantsSocket)]
    }

    @Test func readsFromAFreshHelperAndLeavesTheServingDaemonAlone() async throws {
        let paths = try Self.installedHelper()
        let helper = StubHelper(clock: .init(), serving: [paths.socket], outputs: [Self.output(accessibility: true, screenRecording: false)])
        let grants = try await Self.runtime(paths, helper).grants()
        #expect(grants == HelperGrants(accessibility: true, screenRecording: false))
        #expect(await helper.events == Self.freshRead(paths))
        #expect(await helper.serving(socket: paths.socket) != nil)
    }

    @Test func aReaderThatDoesNotAnswerIsStillStopped() async throws {
        let paths = try Self.installedHelper()
        let helper = StubHelper(clock: .init())
        await #expect(throws: StubHelper.Failure.self) { try await Self.runtime(paths, helper).grants() }
        #expect(await helper.events == Self.freshRead(paths))
        #expect(await helper.serving(socket: paths.grantsSocket) == nil)
    }

    @Test(arguments: [
        (HelperPermission.accessibility, false, true),
        (.screenRecording, false, false),
        (.screenRecording, true, true),
        (.accessibility, true, false),
    ])
    func asksOnlyWhenTheClickedGrantIsTheHelpersNextOne(clicked: HelperPermission, accessibility: Bool, asks: Bool) async throws {
        let paths = try Self.installedHelper()
        let helper = StubHelper(clock: .init(), outputs: [Self.output(accessibility: accessibility, screenRecording: false)])
        try await Self.runtime(paths, helper).requestGrant(clicked)
        let request = HelperLaunch(bundle: paths.helperBundle, arguments: ["--cua-internal-permission-probe-request"])
        #expect(await helper.events.contains(.request(request)) == asks)
    }

    /// macOS can keep a running daemon on the answer it had before the grant.
    @Test func aGrantThatArrivesWhileADaemonServesOutdatesThatDaemonUntilItIsReplaced() async throws {
        let paths = try Self.installedHelper()
        let helper = StubHelper(clock: .init(), outputs: [
            Self.output(accessibility: false, screenRecording: false),
            Self.output(accessibility: true, screenRecording: false),
        ])
        let runtime = Self.runtime(paths, helper)
        _ = try await runtime.ensure()
        _ = try await runtime.grants()
        #expect(await !runtime.helperNeedsRestart())

        _ = try await runtime.grants()
        #expect(await runtime.helperNeedsRestart())
        let outdated = await helper.serving(socket: paths.socket)

        // Agents still using it keep it.
        await helper.attach(proxies: 2)
        _ = try await runtime.ensure()
        #expect(await helper.serving(socket: paths.socket) == outdated)
        #expect(await runtime.helperNeedsRestart())

        await helper.attach(proxies: 0)
        _ = try await runtime.ensure()
        #expect(await helper.serving(socket: paths.socket) != outdated)
        #expect(await !runtime.helperNeedsRestart())
    }

    @Test func aMissingHelperIsNeverLaunched() async {
        let paths = CuaPaths(applicationsDirectory: URL(fileURLWithPath: "/nonexistent"), userID: 501)
        let helper = StubHelper(clock: .init())
        await #expect(throws: CocoaError.self) { try await Self.runtime(paths, helper).grants() }
        await #expect(throws: CocoaError.self) { try await Self.runtime(paths, helper).requestGrant(.accessibility) }
        #expect(await helper.events.isEmpty)
    }
}
