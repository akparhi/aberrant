import Foundation
import AberrantCore
import Testing

/// Replays hook sequences recorded from a real Claude Code session through decode and the reducer.
@Suite struct RecordedClaudeHooksTests {
    private let project = WorkspaceFixtures.aberrant.id
    private let tab = TabID(rawValue: UUID())
    private let claude = AgentKey(rawValue: "43571:1800000000")

    @Test(arguments: [
        ("question", RecordedClaudeHooks.questionInBypassMode),
        ("permission", RecordedClaudeHooks.permission),
        ("question beside a background subagent", RecordedClaudeHooks.questionWithBackgroundSubagent),
    ]) func aQuestionOrPermissionPromptNeedsInput(_: String, hooks: [String]) throws {
        #expect(try status(after: hooks) == .needsInput)
    }

    @Test func aBackgroundSubagentWorkingAfterTheQuestionLeavesItWaiting() throws {
        let subagentCall = #"{"session_id":"session","hook_event_name":"PostToolUse","tool_name":"Bash","agent_id":"subagent"}"#
        #expect(try status(after: RecordedClaudeHooks.questionInBypassMode + [subagentCall]) == .needsInput)
    }

    @Test(arguments: [
        ("normal turn", RecordedClaudeHooks.normal),
        ("answered question", RecordedClaudeHooks.questionAnswered),
    ]) func aCompletedTurnIsIdle(_: String, hooks: [String]) throws {
        #expect(try status(after: hooks) == .idle)
    }

    @Test(arguments: [
        ("tool call", RecordedClaudeHooks.interruptedTool),
        ("question", RecordedClaudeHooks.questionInBypassMode),
        ("permission", RecordedClaudeHooks.permission),
    ]) func anInterruptInTheTranscriptGoesIdle(_: String, hooks: [String]) throws {
        #expect(try status(after: hooks) != .idle)
        #expect(try status(after: hooks, interrupted: true) == .idle)
    }

    @Test func idlePromptNotificationLeavesAFinishedTurnIdle() throws {
        // From the hooks docs: Claude sends idle_prompt after a minute at the prompt.
        let idlePrompt = #"{"session_id":"session","hook_event_name":"Notification","notification_type":"idle_prompt"}"#
        #expect(try status(after: RecordedClaudeHooks.normal + [idlePrompt]) == .idle)
    }

    private func status(after hooks: [String], interrupted: Bool = false) throws -> AgentStatus {
        var state = WorkspaceState(
            tabs: [project: [Tab(id: tab, project: project, content: .terminal(TerminalSession()))]],
            selectedTab: [project: tab],
            theme: WorkspaceFixtures.oldestHouse
        )
        reduce(&state, tab: tab, hook: .started(AgentInstance(key: claude, agent: "claude", sessionID: "session")))
        for hook in hooks {
            if let event = try HookEvents.decode(Data(hook.utf8), agentKey: claude) { reduce(&state, tab: tab, hook: event) }
        }
        if interrupted { _ = reduce(&state, .signal(tab, claude, .interrupted)) }
        return projectStatus(state.tabs[project, default: []])
    }
}

@Suite struct ClaudeInterruptTests {
    @Test(arguments: [
        #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#,
        #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"rejected","tool_use_id":"t"},{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#,
        #"{"type":"user","message":{"role":"user","content":"[Request interrupted by user]"}}"#,
    ]) func recognisesInterruptMessages(line: String) {
        #expect(ClaudeInterrupt.isInterrupt(Substring(line)))
    }

    @Test(arguments: [
        #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#,
        #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"Why did I see [Request interrupted by user]?"}]}}"#,
        #"{"type":"last-prompt","leafUuid":"x"}"#,
    ]) func ignoresOtherLines(line: String) {
        #expect(!ClaudeInterrupt.isInterrupt(Substring(line)))
    }

    @Test func tailReadsOnlyCompleteLinesAppendedAfterItStarted() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "transcript-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("old\n".utf8).write(to: url)
        var tail = TranscriptTail(url: url)

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("first\nsec".utf8))
        #expect(tail.readLines() == ["first"])
        try handle.write(contentsOf: Data("ond\n".utf8))
        #expect(tail.readLines() == ["second"])
        #expect(tail.readLines().isEmpty)
    }
}
