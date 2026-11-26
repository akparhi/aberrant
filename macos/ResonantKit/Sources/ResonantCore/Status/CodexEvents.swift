import Foundation

public enum CodexEvents {
    public struct Event: Equatable, Sendable {
        public let sessionID: String
        public let signal: StatusSignal
    }

    public static func decode(_ data: Data) -> Event? {
        guard let payload = try? JSONDecoder().decode(NotifyPayload.self, from: data),
              payload.type == "agent-turn-complete",
              !payload.threadID.isEmpty else { return nil }
        return Event(sessionID: payload.threadID, signal: .turnFinished)
    }

    private struct NotifyPayload: Decodable {
        let type: String
        let threadID: String

        enum CodingKeys: String, CodingKey {
            case type
            case threadID = "thread-id"
        }
    }
}
