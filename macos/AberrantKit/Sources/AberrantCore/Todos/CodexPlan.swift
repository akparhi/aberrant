import Foundation

public enum CodexPlan {
    public enum ParseError: Error {
        case invalidPlan
    }

    /// The last `update_plan` call in a Codex rollout, or nil when there is none. Codex 0.172.0 records it as an
    /// `exec` custom tool call whose input is JavaScript. Only complete JSONL lines are read.
    public static func parse(rollout: Data) throws -> TodoList? {
        var plan: [TodoItem]?
        guard let lastNewline = rollout.lastIndex(of: 0x0A) else { return nil }
        for line in rollout[..<lastNewline].split(separator: 0x0A) {
            guard let record = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  record["type"] as? String == "response_item",
                  let payload = record["payload"] as? [String: Any] else { continue }
            switch (payload["type"] as? String, payload["name"] as? String) {
            case ("custom_tool_call", "exec"):
                guard let script = payload["input"] as? String else { continue }
                for call in script.components(separatedBy: "update_plan(").dropFirst() {
                    plan = try items(inCallArguments: call)
                }
            case ("function_call", "update_plan"):
                guard let arguments = payload["arguments"] as? String else { continue }
                plan = try items(inCallArguments: arguments)
            default:
                break
            }
        }
        return plan.map { TodoList(source: .codex, items: $0) }
    }

    private static let stepPattern = #"["']?step["']?\s*:\s*("(?:[^"\\]|\\.)*")\s*,\s*["']?status["']?\s*:\s*"(\w+)""#

    private static func items(inCallArguments text: String) throws -> [TodoItem] {
        let regex = try NSRegularExpression(pattern: stepPattern)
        let range = NSRange(text.startIndex..., in: text)
        return try regex.matches(in: text, range: range).enumerated().map { index, match in
            guard let stepRange = Range(match.range(at: 1), in: text),
                  let statusRange = Range(match.range(at: 2), in: text),
                  let status = TodoStatus(rawValue: String(text[statusRange])),
                  let step = try JSONSerialization.jsonObject(
                      with: Data(text[stepRange].utf8), options: .fragmentsAllowed
                  ) as? String else { throw ParseError.invalidPlan }
            return TodoItem(id: "codex:\(index + 1)", text: step, status: status)
        }
    }
}
