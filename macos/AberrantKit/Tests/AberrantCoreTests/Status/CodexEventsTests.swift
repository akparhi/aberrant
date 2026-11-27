import Foundation
import AberrantCore
import Testing

struct CodexEventsTests {
    @Test func recordedNotifyPayloadsFinishTheMatchingSession() throws {
        let notifications: [NotifyCapture] = try captures("notify")
        let starts: [StartCapture] = try captures("session-start")
        try #require(!notifications.isEmpty)
        #expect(notifications.count == starts.count)

        for notification in notifications {
            let start = try #require(starts.first { $0.ppid == notification.ppid })
            let argument = try #require(notification.args.last)
            let event = try #require(CodexEvents.decode(Data(argument.utf8)))
            #expect(event.sessionID == start.payload.session_id)
            #expect(event.signal == .turnFinished)
        }
    }

    @Test(arguments: [
        "not JSON",
        #"{"type":"session-start","thread-id":"thread-a"}"#,
        #"{"type":"agent-turn-complete"}"#,
        #"{"type":"agent-turn-complete","thread-id":""}"#,
        #"{"type":"agent-turn-complete","thread-id":42}"#,
    ])
    func unsupportedOrInvalidPayloadProducesNoEvent(_ argument: String) {
        #expect(CodexEvents.decode(Data(argument.utf8)) == nil)
    }

    private struct NotifyCapture: Decodable {
        let ppid: Int
        let args: [String]
    }

    private struct StartCapture: Decodable {
        struct Payload: Decodable {
            let session_id: String
        }

        let ppid: Int
        let payload: Payload
    }

    private func captures<Record: Decodable>(_ name: String) throws -> [Record] {
        let repositoryRoot = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in
            url.deletingLastPathComponent()
        }
        let fixture = repositoryRoot.appendingPathComponent("aberrant/fixtures/hooks/codex/\(name).jsonl")
        let decoder = JSONDecoder()
        let lines = try String(contentsOf: fixture, encoding: .utf8).split(whereSeparator: \.isNewline)
        return try lines.map { try decoder.decode(Record.self, from: Data($0.utf8)) }
    }
}
