import Foundation

public enum ClaudeTaskFiles {
    public static func parse(_ data: Data) throws -> TodoItem {
        let task = try JSONDecoder().decode(TaskRecord.self, from: data)
        return TodoItem(
            id: task.id,
            text: task.subject,
            activeText: task.activeForm,
            status: task.status,
            blockedBy: task.blockedBy
        )
    }

    private struct TaskRecord: Decodable {
        let id: String
        let subject: String
        let activeForm: String?
        let status: TodoStatus
        let blockedBy: [String]
    }
}
