import AberrantCore
import SwiftUI

extension GalleryScene {
    static let todosScenes: [GalleryScene] = [
        GalleryScene("todos", size: CGSize(width: 640, height: 405)) { _ in
            TodosGallery()
        },
    ]
}

struct TodosGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 1) {
            TodosView(sessionTitle: "Claude · plan", state: .available(Self.todoList), agentCalls: Self.agentCalls)
                .frame(width: 320)
            VStack(spacing: 1) {
                TodosView(sessionTitle: "Claude · research", state: .loading)
                TodosView(sessionTitle: "Claude · draft", state: .empty)
                TodosView(sessionTitle: "Codex · plan", state: .available(Self.codexList))
                TodosView(sessionTitle: "Codex · review", state: .unavailable)
            }
        }
        .background(chrome.border.swiftUIColor)
    }

    static let todoList = TodoList(source: .claude, items: [
        TodoItem(id: "1", text: "Read the PR viewer research notes", status: .completed),
        TodoItem(id: "2", text: "Wire the PR chip", activeText: "Wiring the PR chip…", status: .inProgress),
        TodoItem(id: "3", text: "Draw the PR list frame", status: .completed),
        TodoItem(id: "4", text: "Draw the viewer frame", status: .pending),
        TodoItem(id: "5", text: "Draw the popped-out tab", status: .pending, blockedBy: ["2"]),
        TodoItem(id: "6", text: "Export and check frames", status: .pending),
    ])

    static let agentCalls = [
        TodosView.AgentCall(id: "toolu_explore", name: "Explore", todoID: "2", todos: [
            TodoItem(id: "1", text: "Find the tab’s linked PRs", status: .completed),
        ]),
        TodosView.AgentCall(id: "toolu_plan", name: "Plan", todoID: "2", todos: [
            TodoItem(id: "1", text: "Sketch the Code tab layout", status: .pending),
        ]),
    ]

    private static let codexList = TodoList(source: .codex, items: [
        TodoItem(id: "1", text: "Port the review prompt", status: .completed),
        TodoItem(id: "2", text: "Run the eval", status: .pending),
    ])
}
