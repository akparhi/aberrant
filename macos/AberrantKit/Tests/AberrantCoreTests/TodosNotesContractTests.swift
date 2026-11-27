import Foundation
import AberrantCore
import Testing

@Suite("Contracts.TodosNotes")
struct Contracts_TodosNotes {
    @Test func todoStatesStayScopedToTheTab() async throws {
        let published = TabID(rawValue: UUID())
        let claude = TabID(rawValue: UUID())
        let codex = TabID(rawValue: UUID())
        let ambiguous = TabID(rawValue: UUID())
        let source: any TodoSource = FakeTodoSource(states: [
            published: .available(TodoFixtures.published),
            claude: .available(TodoFixtures.claude),
            codex: .available(TodoFixtures.codex),
            ambiguous: .ambiguous,
        ])

        var publishedUpdates = await source.updates(for: published).makeAsyncIterator()
        guard case .available(let list) = await publishedUpdates.next() else {
            Issue.record("Expected the tab's published list")
            return
        }
        #expect(list.source.label == "Published by the agent")
        #expect(list.items.first { $0.id == "test" }?.parentID == "review")

        var claudeUpdates = await source.updates(for: claude).makeAsyncIterator()
        guard case .available(let tasks) = await claudeUpdates.next() else {
            Issue.record("Expected the tab's Claude tasks")
            return
        }
        #expect(tasks.source.label == "Claude Code tasks")
        #expect(tasks.items.last?.blockedBy == ["1"])

        var codexUpdates = await source.updates(for: codex).makeAsyncIterator()
        guard case .available(let plan) = await codexUpdates.next() else {
            Issue.record("Expected the tab's Codex plan")
            return
        }
        #expect(plan.source.label == "Codex plan")
        #expect(plan.items.map(\.text) == ["One", "Two"])
        #expect(plan.items.map(\.status) == [.completed, .inProgress])

        var ambiguousUpdates = await source.updates(for: ambiguous).makeAsyncIterator()
        #expect(await ambiguousUpdates.next() == .ambiguous)
        var missingUpdates = await source.updates(for: TabID(rawValue: UUID())).makeAsyncIterator()
        #expect(await missingUpdates.next() == .unavailable)
    }

    @Test func publishedPayloadAcceptsWireKeysAndOptionalIDs() throws {
        let json = """
            {"items":[{"text":"Run tests","active_text":"Running tests","status":"in_progress","parent_id":"review"},
                      {"id":"review","text":"Review launch changes","status":"pending"}]}
            """
        let payload = try JSONDecoder().decode(PublishedTodos.self, from: Data(json.utf8))
        try payload.validate()
        let child = try #require(payload.items.first)
        #expect(child.id == nil)
        #expect(child.activeText == "Running tests")
        #expect(child.status == .inProgress)
        #expect(child.parentID == "review")
    }

    @Test func publishedPayloadEnforcesCountTextAndParentLimits() throws {
        let item = PublishedTodos.Item(text: String(repeating: "x", count: 500), status: .pending)
        try PublishedTodos(items: Array(repeating: item, count: 200)).validate()
        #expect(throws: PublishedTodos.ValidationError.tooManyItems) {
            try PublishedTodos(items: Array(repeating: item, count: 201)).validate()
        }
        let longItem = PublishedTodos.Item(text: item.text + "x", status: .pending)
        #expect(throws: PublishedTodos.ValidationError.textTooLong) {
            try PublishedTodos(items: [longItem]).validate()
        }
        let orphan = PublishedTodos.Item(text: "Run tests", status: .pending, parentID: "missing")
        #expect(throws: PublishedTodos.ValidationError.unknownParent("missing")) {
            try PublishedTodos(items: [orphan]).validate()
        }
        let identified = PublishedTodos.Item(id: "review", text: "Review", status: .pending)
        #expect(throws: PublishedTodos.ValidationError.duplicateID("review")) {
            try PublishedTodos(items: [identified, identified]).validate()
        }
    }

    @Test func notesRejectStaleUpdatesEvenWhenContentMatches() async throws {
        let project = ProjectID(rawValue: "aberrant")
        let other = ProjectID(rawValue: "other")
        let notes: any NotesService = FakeNotesService(contents: [project: NotesFixtures.scratchpad])
        let initial = try await notes.read(projectID: project)
        #expect(initial.content == NotesFixtures.scratchpad)
        let updated = try await notes.update(projectID: project, content: "Reviewed", baseRevision: initial.revision)
        #expect(updated.revision != initial.revision)
        await #expect(throws: NotesError.conflict) {
            try await notes.update(projectID: project, content: "Reviewed", baseRevision: initial.revision)
        }
        #expect(try await notes.read(projectID: project) == updated)
        #expect(try await notes.read(projectID: other).content.isEmpty)
    }

    @Test func notesAppendOncePerOperationKey() async throws {
        let project = ProjectID(rawValue: "aberrant")
        let other = ProjectID(rawValue: "other")
        let notes: any NotesService = FakeNotesService(contents: [project: "Draft\n"])
        let first = try await notes.append(projectID: project, text: "Review", operationKey: "first")
        let second = try await notes.append(projectID: project, text: "Review", operationKey: "second")
        let replay = try await notes.append(projectID: project, text: "Review", operationKey: "first")
        #expect(first.content == "Draft\nReview")
        #expect(second.content == "Draft\nReview\nReview")
        #expect(replay == first)
        #expect(try await notes.read(projectID: project) == second)
        #expect(try await notes.append(projectID: other, text: "Review", operationKey: "first").content == "Review")
    }
}
