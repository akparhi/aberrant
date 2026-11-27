import Foundation
import AberrantCore
import Testing

@Suite("Todos.Published")
struct Todos_Published {
    private let store = PublishedTodoStore()
    private let tab = TabID(rawValue: UUID())
    private let initial = PublishedTodos(items: [.init(id: "draft", text: "Draft changes", status: .pending)])

    @Test func replacementIsTabScopedAndReplayDoesNotDuplicateItems() async throws {
        let otherTab = TabID(rawValue: UUID())
        let otherList = try await store.replace(initial, for: otherTab)
        try await store.replace(initial, for: tab)
        let payload = PublishedTodos(items: [
            .init(text: "Run tests", status: .pending, parentID: "published-1"),
            .init(id: "published-1", text: "Review changes", status: .inProgress),
        ])
        let first = try await store.replace(payload, for: tab)
        let replay = try await store.replace(payload, for: tab)

        #expect(first == replay)
        #expect(await store.list(for: tab) == replay)
        #expect(await store.list(for: otherTab) == otherList)
        #expect(replay.source == .published)
        #expect(replay.items.map(\.text) == ["Run tests", "Review changes"])
        #expect(Set(replay.items.map(\.id)).count == 2)
        #expect(replay.items.first?.parentID == replay.items.last?.id)
    }

    @Test func updateChangesOnlyTheNamedItemAndRejectsInvalidEdits() async throws {
        let original = try await store.replace(PublishedTodos(items: [
            .init(id: "review", text: "Review changes", status: .pending),
            .init(text: "Run tests", activeText: "Running tests", status: .pending, parentID: "review"),
        ]), for: tab)
        let childID = try #require(original.items.last?.id)
        let updated = try await store.update(id: childID, for: tab, status: .inProgress)
        #expect(updated.items == [
            original.items[0],
            TodoItem(id: childID, text: "Run tests", activeText: "Running tests", status: .inProgress, parentID: "review"),
        ])
        let edited = try await store.update(id: childID, for: tab, text: "Run package tests")
        #expect(edited.items.last?.text == "Run package tests")
        #expect(edited.items.last?.status == .inProgress)

        await #expect(throws: PublishedTodoStore.UpdateError.unknownItem("missing")) {
            try await store.update(id: "missing", for: tab, status: .completed)
        }
        await #expect(throws: PublishedTodoStore.UpdateError.textTooLong) {
            try await store.update(id: childID, for: tab, text: String(repeating: "x", count: 501))
        }
        #expect(await store.list(for: tab) == edited)
    }

    @Test func invalidReplacementLeavesThePreviousListIntact() async throws {
        let previous = try await store.replace(initial, for: tab)
        let orphan = PublishedTodos.Item(text: "Run tests", status: .pending, parentID: "missing")
        await #expect(throws: PublishedTodos.ValidationError.unknownParent("missing")) {
            try await store.replace(PublishedTodos(items: [orphan]), for: tab)
        }
        let item = PublishedTodos.Item(text: "Run tests", status: .pending)
        await #expect(throws: PublishedTodos.ValidationError.tooManyItems) {
            try await store.replace(PublishedTodos(items: Array(repeating: item, count: 201)), for: tab)
        }
        #expect(await store.list(for: tab) == previous)
    }

    @Test func onlyCloseAndSessionClearDropTheirTabsLists() async throws {
        let closedTab = TabID(rawValue: UUID())
        let clearedTab = TabID(rawValue: UUID())
        let list = try await store.replace(initial, for: tab)
        try await store.replace(initial, for: closedTab)
        try await store.replace(initial, for: clearedTab)
        let instance = AgentInstance(key: AgentKey(rawValue: "claude-process"), agent: "claude", sessionID: "session")

        // SessionStart from a compact reaches the workspace as a started event.
        await store.agentEvent(.started(instance), for: clearedTab)
        #expect(await store.list(for: clearedTab) == list)
        await store.agentEvent(.cleared(instance), for: clearedTab)
        await store.tabClosed(closedTab)
        #expect(await store.list(for: clearedTab) == nil)
        #expect(await store.list(for: closedTab) == nil)
        #expect(await store.list(for: tab) == list)
    }
}
