import Foundation
import os
import AberrantCore
import Testing

@Suite("Todos.Feed", .timeLimit(.minutes(1)))
struct Todos_Feed {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let probe = SourceProbe()

    @Test func refusesToOpenSourcesWithoutAMappedVisibleSession() async {
        let feed = TodoFeed(observe: probe.open)
        var updates = feed.updates.makeAsyncIterator()
        #expect(await updates.next()?.state == .unavailable)
        await feed.setBinding(.ambiguous)
        #expect(await updates.next()?.state == .ambiguous)
        await feed.setBinding(.unsupported)
        #expect(await updates.next()?.state == .unsupported)
        await feed.setBinding(.unavailable)
        #expect(await updates.next()?.state == .unavailable)
        await feed.setBinding(.hidden)
        #expect(probe.events.isEmpty)
    }

    @Test func generationChangeClosesThePreviousSourceBeforeOpeningTheNext() async throws {
        let feed = TodoFeed(observe: probe.open)
        var updates = feed.updates.makeAsyncIterator()
        let first = session(generation: 1)
        let second = session(generation: 2)
        let transcript = try #require(first.transcript)
        let source = TodoFeed.Source.transcript(transcript)

        await feed.setBinding(.mapped(first))
        #expect(await updates.next()?.state == .loading)
        let oldList = state(text: "Finish the first session")
        probe.send(.init(state: oldList))
        #expect(await updates.next()?.state == oldList)

        await feed.setBinding(.mapped(second))
        await feed.setBinding(.mapped(second))
        #expect(await updates.next()?.state == .loading)
        let newList = state(text: "Start the new session")
        probe.send(.init(state: newList))
        #expect(await updates.next()?.state == newList)

        await feed.setBinding(.hidden)
        await feed.setBinding(.hidden)
        #expect(await updates.next()?.state == .unavailable)
        #expect(probe.events == [.open(1, source), .close(1, source), .open(2, source), .close(2, source)])
    }

    @Test func existingTaskDirectoryTakesPriorityEvenIfItHasNoTodos() async throws {
        let feed = TodoFeed(observe: probe.open)
        var updates = feed.updates.makeAsyncIterator()
        let mapped = session(generation: 1)
        let transcript = try #require(mapped.transcript)
        await feed.setBinding(.mapped(mapped))
        #expect(await updates.next()?.state == .loading)
        #expect(probe.events == [.open(1, .transcript(transcript))])

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        await feed.setBinding(.mapped(mapped))
        #expect(await updates.next()?.state == .loading)
        probe.send(.init(state: .empty))
        #expect(await updates.next()?.state == .empty)
        await feed.setBinding(.hidden)
        #expect(probe.events == [
            .open(1, .transcript(transcript)), .close(1, .transcript(transcript)),
            .open(1, .taskFiles(directory)), .close(1, .taskFiles(directory)),
        ])
    }

    @Test func exposesChildTodosUnderTheirAgentCallEvenWithoutParentTodos() async throws {
        let root = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let fixture = root.appending(path: "aberrant/fixtures/todos/claude-2.1.332")
        let parent = fixture.appending(path: "projects/-fixture-workspace/6d69290c-2b22-4ab7-81e6-096e7ff4e396")
        let agentID = "ae6830d91e9172dac"
        var records = try Data(contentsOf: parent.appendingPathExtension("jsonl"))
        let clear = #"{"type":"assistant","isSidechain":false,"message":{"content":[{"type":"tool_use","name":"TodoWrite","input":{"todos":[]}}]}}"#
        records.append(contentsOf: "\n\(clear)\n".utf8)
        let transcript = try ClaudeTranscriptTodos.parse(
            parent: records,
            subagents: [agentID: Data(contentsOf: parent.appending(path: "subagents/agent-\(agentID).jsonl"))],
            agentEvents: Data(contentsOf: fixture.appending(path: "subagent-events.jsonl"))
        )

        let feed = TodoFeed(observe: probe.open)
        var updates = feed.updates.makeAsyncIterator()
        await feed.setBinding(.mapped(session(generation: 1)))
        #expect(await updates.next()?.state == .loading)
        probe.send(.init(transcript: transcript))
        let snapshot = try #require(await updates.next())
        #expect(snapshot.state == .empty)
        #expect(snapshot.subagents.map(\.toolUseID) == ["toolu_018dQeg9QNHGRDy75gZD7rxq"])
        #expect(snapshot.subagents.first?.list.items.map(\.text) == ["Fold paper"])
        await feed.setBinding(.hidden)
        #expect(await updates.next()?.subagents.isEmpty == true)
    }

    private func session(generation: Int) -> TodoFeed.Session {
        .init(sessionID: "claude-session", generation: generation, taskDirectory: directory,
              transcript: directory.appendingPathExtension("jsonl"))
    }

    private func state(text: String) -> TodoSourceState {
        .available(TodoList(source: .claude, items: [TodoItem(id: "1", text: text, status: .pending)]))
    }

    private struct SourceProbe {
        enum Event: Equatable, Sendable {
            case open(Int, TodoFeed.Source)
            case close(Int, TodoFeed.Source)
        }

        private struct State {
            var events: [Event] = []
            var output: AsyncStream<TodoFeed.Snapshot>.Continuation?
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        var events: [Event] { state.withLock { $0.events } }

        func open(session: TodoFeed.Session, source: TodoFeed.Source) -> TodoFeed.Observation {
            let (updates, output) = AsyncStream<TodoFeed.Snapshot>.makeStream()
            state.withLock {
                $0.events.append(.open(session.generation, source))
                $0.output = output
            }
            return TodoFeed.Observation(updates: updates) {
                state.withLock { $0.events.append(.close(session.generation, source)) }
                output.finish()
            }
        }

        func send(_ snapshot: TodoFeed.Snapshot) {
            let output = state.withLock { $0.output }
            output?.yield(snapshot)
        }
    }
}
