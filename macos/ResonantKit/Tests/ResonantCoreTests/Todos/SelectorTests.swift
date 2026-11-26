import Foundation
import ResonantCore
import Testing

@Suite("Todos.Selector")
struct Todos_Selector {
    private func caption(_ state: TodoSourceState) -> String? {
        if case .available(let list) = state { list.source.label } else { nil }
    }

    @Test func publishedBeatsClaudeBeatsCodex() {
        let all = TodoSourceSelector(
            published: .available(TodoFixtures.published),
            claude: .available(TodoFixtures.claude),
            codex: .available(TodoFixtures.codex))
        #expect(caption(all.select()) == "Published by the agent")

        let noPublished = TodoSourceSelector(
            claude: .available(TodoFixtures.claude), codex: .available(TodoFixtures.codex))
        #expect(caption(noPublished.select()) == "Claude Code tasks")

        let codexOnly = TodoSourceSelector(codex: .available(TodoFixtures.codex))
        #expect(caption(codexOnly.select()) == "Codex plan")
    }

    @Test func emptyPublishedListFallsThrough() {
        let selector = TodoSourceSelector(
            published: .available(TodoList(source: .published, items: [])),
            claude: .available(TodoFixtures.claude))
        #expect(caption(selector.select()) == "Claude Code tasks")
    }

    @Test func onlyEmptyListsReportEmpty() {
        let selector = TodoSourceSelector(published: .available(TodoList(source: .published, items: [])))
        #expect(selector.select() == .empty)
    }

    @Test func tabWithNoSourceIsUnavailable() {
        #expect(TodoSourceSelector().select() == .unavailable)
    }

    @Test func nonListStatesSurfaceWhenNoListExists() {
        #expect(TodoSourceSelector(claude: .ambiguous, codex: .unsupported).select() == .ambiguous)
        #expect(TodoSourceSelector(claude: .unsupported).select() == .unsupported)
        #expect(TodoSourceSelector(claude: .loading, codex: .empty).select() == .loading)
    }
}
