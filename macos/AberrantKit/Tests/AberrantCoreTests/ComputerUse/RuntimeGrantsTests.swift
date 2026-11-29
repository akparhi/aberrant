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

    static func check(_ paths: CuaPaths) -> HelperCommand {
        HelperCommand(executable: paths.executable, arguments: ["call", "check_permissions", #"{"prompt":false}"#, "--socket", paths.socket.path])
    }

    static func runtime(_ paths: CuaPaths, _ helper: StubHelper) -> ComputerUseRuntime {
        let clock = ComputerUse_Runtime.ManualClock()
        return ComputerUseRuntime(paths: paths, launcher: helper, now: { clock.now }, sleep: clock.sleep)
    }

    @Test func readsTheGrantsFromADaemonItStarts() async throws {
        let paths = try Self.installedHelper()
        let helper = StubHelper(clock: .init(), outputs: [Self.output(accessibility: true, screenRecording: false)])
        let grants = try await Self.runtime(paths, helper).grants()
        #expect(grants == HelperGrants(accessibility: true, screenRecording: false))
        #expect(await helper.events.last == .run(Self.check(paths)))
        #expect(await helper.events.filter { $0 == .stop }.isEmpty)
    }

    @Test func restartsAnIdleDaemonThatStillReportsAGrantMissing() async throws {
        let paths = try Self.installedHelper()
        let helper = StubHelper(clock: .init(), running: true, outputs: [
            Self.output(accessibility: true, screenRecording: false), Self.output(accessibility: true, screenRecording: true),
        ])
        let grants = try await Self.runtime(paths, helper).grants()
        #expect(grants == HelperGrants(accessibility: true, screenRecording: true))
        #expect(await helper.events.filter { $0 == .stop }.count == 1)
    }

    @Test func keepsADaemonAnAgentIsUsing() async throws {
        let paths = try Self.installedHelper()
        let helper = StubHelper(clock: .init(), running: true, proxiesPerPoll: [1], outputs: [
            Self.output(accessibility: false, screenRecording: false),
        ])
        let grants = try await Self.runtime(paths, helper).grants()
        #expect(grants == HelperGrants(accessibility: false, screenRecording: false))
        #expect(await helper.events.filter { $0 == .stop }.isEmpty)
    }

    @Test func requestOpensTheHelperAsItsOwnApp() async throws {
        let paths = try Self.installedHelper()
        let helper = StubHelper(clock: .init())
        try await Self.runtime(paths, helper).requestGrant()
        let request = HelperLaunch(bundle: paths.helperBundle, arguments: ["--cua-internal-permission-probe-request"])
        #expect(await helper.events == [.open(request)])
    }

    @Test func aMissingHelperIsNeverLaunched() async {
        let paths = CuaPaths(applicationsDirectory: URL(fileURLWithPath: "/nonexistent"), userID: 501)
        let helper = StubHelper(clock: .init())
        await #expect(throws: CocoaError.self) { try await Self.runtime(paths, helper).grants() }
        await #expect(throws: CocoaError.self) { try await Self.runtime(paths, helper).requestGrant() }
        #expect(await helper.events.isEmpty)
    }
}
