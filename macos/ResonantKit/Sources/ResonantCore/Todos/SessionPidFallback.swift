import Foundation

/// A process in a tab's foreground group. `startTime` is the `ps -o lstart` text, as Claude writes it to `procStart`.
public struct ForegroundProcess: Equatable, Sendable {
    public let pid: Int32
    public let startTime: String

    public init(pid: Int32, startTime: String) {
        self.pid = pid
        self.startTime = startTime
    }
}

/// The fields of `~/.claude/sessions/<pid>.json` that identify a session.
public struct ClaudeSessionRecord: Decodable, Equatable, Sendable {
    public let pid: Int32
    public let sessionId: String
    public let procStart: String

    public init(pid: Int32, sessionId: String, procStart: String) {
        self.pid = pid
        self.sessionId = sessionId
        self.procStart = procStart
    }
}

public enum SessionPidFallback {
    /// Maps a tab's foreground group to a Claude session id.
    ///
    /// The group leader is the launcher, so every member is checked. A process counts as Claude only when a
    /// record names its pid and its start time matches, which also rejects a recycled pid. Returns nil when no
    /// member matches, or when members match different sessions, because nothing is guessed.
    public static func sessionID(group: [ForegroundProcess], records: [ClaudeSessionRecord]) -> String? {
        let matched = Set(group.compactMap { process in
            records.first { $0.pid == process.pid && normalized($0.procStart) == normalized(process.startTime) }?.sessionId
        })
        return matched.count == 1 ? matched.first : nil
    }

    public static func parse(_ data: Data) throws -> ClaudeSessionRecord {
        try JSONDecoder().decode(ClaudeSessionRecord.self, from: data)
    }

    private static func normalized(_ time: String) -> String {
        time.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
