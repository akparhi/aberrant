public enum TodoFixtures {
    public static let published = TodoList(source: .published, items: [
        TodoItem(id: "review", text: "Review the launch changes", status: .inProgress),
        TodoItem(id: "read", text: "Read the diff", status: .completed, parentID: "review"),
        TodoItem(
            id: "test",
            text: "Run the launch tests",
            activeText: "Running the launch tests",
            status: .inProgress,
            parentID: "review"
        ),
        TodoItem(id: "summary", text: "Summarize the results", status: .pending, parentID: "review"),
    ])

    public static let claude = TodoList(source: .claude, items: [
        TodoItem(id: "1", text: "Run the launch tests", status: .inProgress),
        TodoItem(id: "2", text: "Summarize the results", status: .pending, blockedBy: ["1"]),
    ])

    public static let codex = TodoList(source: .codex, items: [
        TodoItem(id: "1", text: "One", status: .completed),
        TodoItem(id: "2", text: "Two", status: .inProgress),
    ])
}
