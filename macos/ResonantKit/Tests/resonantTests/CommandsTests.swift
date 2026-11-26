import Foundation
import ResonantCore
import XCTest

final class Commands: XCTestCase {
    private let token = "cli-command-test-token"

    func testCatalogRoutesSendTheirPayloadAndKeepTheTokenInHello() async throws {
        let samples: [ControlMethod: (arguments: [String], params: [String: JSONRPC.Value])] = [
            .statusSet: (["working", "--detail", "Reading fixtures"], [
                "status": .string("working"), "detail": .string("Reading fixtures"),
            ]),
            .notify: (["Build", "Ready to review"], ["title": .string("Build"), "body": .string("Ready to review")]),
            .tabRename: (["Release notes"], ["title": .string("Release notes")]),
            .browserOpen: (["https://example.com/docs"], ["url": .string("https://example.com/docs")]),
        ]
        let groups = ["status", "notify", "tab", "browser", "workspace"]
        let recorder = RequestRecorder()
        try withServer(recorder: recorder) { path in
            var exercised: Set<ControlMethod> = []
            for entry in ToolCatalog.entries {
                for route in entry.cli where groups.contains(route.path.first ?? "") {
                    let sample = try XCTUnwrap(samples[entry.method], "Missing fixture for \(route.path)")
                    let args = route.path + sample.arguments
                    let result = try launch(args, socketPath: path)
                    XCTAssertEqual(result.status, 0, "\(args): \(result.stderr)")
                    XCTAssertEqual(result.stdout, "\"received\"\n")
                    XCTAssertEqual(result.stderr, "")
                    exercised.insert(entry.method)
                }
            }
            XCTAssertEqual(exercised, Set(samples.keys))
        }

        let requests = await recorder.requests
        let hello = requests.filter { $0.method == "hello" }
        let calls = requests.filter { $0.method != "hello" }
        XCTAssertEqual(hello.count, samples.count)
        XCTAssertEqual(calls.count, samples.count)
        for request in hello {
            guard case .object(let params) = request.params else { return XCTFail("Missing hello params") }
            XCTAssertEqual(params["token"], .string(token))
        }
        for request in calls {
            let method = try XCTUnwrap(ControlMethod(rawValue: request.method))
            let sample = try XCTUnwrap(samples[method])
            XCTAssertEqual(request.params, .object(sample.params))
            XCTAssertNotNil(request.op)
            XCTAssertNil(try JSONEncoder().encode(request).range(of: Data(token.utf8)))
        }
        XCTAssertEqual(Set(calls.map(\.method)), Set(samples.keys.map(\.rawValue)))
    }

    func testUnlistedRoutesAndInvalidArgumentsNeverReachSocket() async throws {
        let recorder = RequestRecorder()
        try withServer(recorder: recorder) { path in
            let missing = [["workspace", "tab", "new"], ["status", "clear"], ["browser", "close"]]
            let invalid = [
                ["browser", "open"], ["status", "set", "busy"], ["notify", "Title"],
                ["tab", "rename", "New title", "--tab_id", "other-tab"],
                ["status", "set", "idle", "--token", "argv-credential"],
                ["status", "set", "idle", "--detail", "one", "--detail", "two"],
            ]
            for (cases, error) in [(missing, "method_not_found"), (invalid, "invalid_params")] {
                for args in cases {
                    let result = try launch(args, socketPath: path)
                    XCTAssertEqual(result.status, 1, "\(args)")
                    XCTAssertEqual(result.stdout, "")
                    XCTAssertEqual(result.stderr, "resonant: \(error)\n")
                }
            }
        }
        let requests = await recorder.requests
        XCTAssertTrue(requests.isEmpty)
    }

    private func withServer(recorder: RequestRecorder, body: (String) throws -> Void) throws {
        let directory = URL(fileURLWithPath: "/tmp/rsn-cli-\(UUID().uuidString.prefix(12))")
        let path = directory.appendingPathComponent("control.sock").path
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = try ControlSocketServer(socketPath: path) {
            { request in await recorder.receive(request) }
        }
        defer { server.stop() }
        try body(path)
    }

    private func launch(_ arguments: [String], socketPath: String) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("resonant")
        process.arguments = arguments
        process.environment = ["RESONANT_SOCKET": socketPath, "RESONANT_TAB_TOKEN": token]
        XCTAssertFalse(try XCTUnwrap(process.arguments).contains { $0.contains(token) })
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            try XCTUnwrap(String(bytes: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)),
            try XCTUnwrap(String(bytes: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8))
        )
    }

    private actor RequestRecorder {
        private(set) var requests: [JSONRPC.Request] = []

        func receive(_ request: JSONRPC.Request) -> JSONRPC.Response.Outcome {
            requests.append(request)
            guard request.method == "hello" else { return .result(.string("received")) }
            return .result(.object([
                "protocol": .integer(1), "instance": .string("commands-instance"), "capabilities": .array([.string("tab")]),
            ]))
        }
    }
}
