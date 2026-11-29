import Foundation
import AberrantCore
import Testing

@Suite("ComputerUse.HelperGrants") struct ComputerUse_HelperGrants {
    /// Captured from cua-driver 0.63.0 (`call check_permissions {"prompt":false}`) on a daemon NSWorkspace launched.
    static let captured = #"""
    {
      "accessibility": true,
      "direct_capture_error": null,
      "direct_capture_status": "not_checked",
      "screen_recording": false,
      "screen_recording_capturable": null,
      "source": {
        "attribution": "caller",
        "bundle_id": null,
        "disclaim_env": false,
        "executable": "/Applications/Aberrant Computer Use.app/Contents/MacOS/cua-driver",
        "note": "These booleans reflect the TCC grants of this executable.",
        "parent_pid": 1,
        "pid": 28306,
        "responsible_bundle_id": "dev.aberrant.app.cua",
        "responsible_executable": "/Applications/Aberrant Computer Use.app/Contents/MacOS/cua-driver",
        "responsible_pid": 28306
      }
    }
    """#

    @Test func readsTheHelpersOwnGrants() throws {
        let grants = try HelperGrants(checkPermissionsOutput: Data(Self.captured.utf8), helperBundleID: "dev.aberrant.app.cua")
        #expect(grants == HelperGrants(accessibility: true, screenRecording: false))
        #expect(grants[.accessibility])
        #expect(!grants[.screenRecording])
    }

    @Test func rejectsGrantsMacOSChargedToAnotherProcess() {
        let output = Data(Self.captured.replacingOccurrences(of: "\"dev.aberrant.app.cua\"", with: "\"dev.aberrant.app\"").utf8)
        #expect(throws: HelperGrants.Failure.attributedElsewhere("dev.aberrant.app")) {
            try HelperGrants(checkPermissionsOutput: output, helperBundleID: "dev.aberrant.app.cua")
        }
    }

    /// The daemon prints its refusal and pending-gate answers as other objects or plain text.
    @Test(arguments: [
        #"{"status":"refused","refusal":{"code":"os_permission_prompt_requires_trusted_host"}}"#,
        "Cua Driver is waiting for permissions",
        #"{"accessibility":true,"screen_recording":true}"#,
    ])
    func rejectsAnythingButAnAttributedAnswer(_ output: String) {
        #expect(throws: HelperGrants.Failure.malformed) {
            try HelperGrants(checkPermissionsOutput: Data(output.utf8), helperBundleID: "dev.aberrant.app.cua")
        }
    }
}
