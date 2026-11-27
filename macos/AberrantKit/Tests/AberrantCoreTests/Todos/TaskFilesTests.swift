import Foundation
import AberrantCore
import Testing

@Suite("Todos.TaskFiles") struct Todos_TaskFiles {
    @Test func readsCapturedSessionAndSharedListTasks() throws {
        let root = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in
            url.deletingLastPathComponent()
        }
        let tasks = root.appending(path: "aberrant/fixtures/todos/claude-2.1.332/tasks")
        let session = try Data(contentsOf: tasks.appending(path: "6d69290c-2b22-4ab7-81e6-096e7ff4e396/1.json"))
        let shared = try Data(contentsOf: tasks.appending(path: "pb04-shared/1.json"))

        #expect(try ClaudeTaskFiles.parse(session) == TodoItem(id: "1", text: "Sort marbles", status: .inProgress))
        #expect(try ClaudeTaskFiles.parse(shared) == TodoItem(id: "1", text: "Stack blocks", status: .pending))
    }

    @Test func preservesActiveWordingAndIncomingDependencies() throws {
        let data = Data("""
            {"id":"3","subject":"Sort marbles","activeForm":"Sorting marbles","status":"in_progress",
             "blocks":["4"],"blockedBy":["1","2"]}
            """.utf8)

        #expect(try ClaudeTaskFiles.parse(data) == TodoItem(
            id: "3", text: "Sort marbles", activeText: "Sorting marbles", status: .inProgress, blockedBy: ["1", "2"]
        ))
    }

    @Test func rejectsTruncatedTask() {
        let data = Data(#"{"id":"1","subject":"Sort marbles","status":"in_progress","blockedBy":[]"#.utf8)
        #expect(throws: DecodingError.self) { try ClaudeTaskFiles.parse(data) }
    }
}
