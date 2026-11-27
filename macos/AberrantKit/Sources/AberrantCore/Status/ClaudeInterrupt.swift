import Foundation

/// Named heuristic: Claude Code runs no hook when the user presses Esc to stop a turn or decline a question or
/// permission prompt. It does append a user message starting `[Request interrupted by user` to the session
/// transcript, so new transcript lines carrying it end the turn. An Esc before the model's first output rewinds the
/// prompt instead and writes nothing, so that case stays Working until the next hook.
public enum ClaudeInterrupt {
    private static let marker = "[Request interrupted by user"

    public static func isInterrupt(_ line: Substring) -> Bool {
        guard line.contains(marker), let entry = try? JSONDecoder().decode(Entry.self, from: Data(line.utf8)),
              entry.type == "user" else { return false }
        return entry.message.texts.contains { $0.hasPrefix(marker) }
    }

    /// Yields once per burst of transcript writes that holds an interrupt. Starts at the file's current end, so earlier
    /// interrupts in a resumed session don't count. Cancel the consuming task to stop.
    public static func watch(_ transcript: URL) throws -> AsyncStream<Void> {
        let changes = try FileWatcher.changes(in: [transcript])
        let start = TranscriptTail(url: transcript)
        return AsyncStream { continuation in
            let task = Task {
                var tail = start
                for await _ in changes where tail.readLines().contains(where: isInterrupt) {
                    continuation.yield()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct Entry: Decodable {
        let type: String
        let message: Message
    }

    private struct Message: Decodable {
        let texts: [String]

        enum CodingKeys: String, CodingKey { case content }
        private struct Block: Decodable { let text: String? }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try? fields.decode(String.self, forKey: .content) {
                texts = [text]
            } else {
                texts = try fields.decode([Block].self, forKey: .content).compactMap(\.text)
            }
        }
    }
}

/// Reads the lines appended to a file since the last read, holding back a final line that has no newline yet.
public struct TranscriptTail: Sendable {
    private let url: URL
    private var offset: UInt64
    private var partial = Data()

    public init(url: URL) {
        self.url = url
        offset = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
    }

    public mutating func readLines() -> [Substring] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        if let end = try? handle.seekToEnd(), end < offset {
            offset = 0
            partial = Data()
        }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
        offset += UInt64(data.count)
        partial.append(data)
        guard let lastNewline = partial.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
        let complete = String(bytes: partial[..<lastNewline], encoding: .utf8)
        partial = Data(partial[partial.index(after: lastNewline)...])
        return complete?.split(separator: "\n") ?? []
    }
}
