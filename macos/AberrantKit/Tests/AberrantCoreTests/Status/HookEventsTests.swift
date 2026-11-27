import Foundation
import AberrantCore
import Testing

@Suite struct HookEventsTests {
    private let agentKey = AgentKey(rawValue: "43571:1800000000")

    // PB-02's observed lifecycle, with session and path labels shortened.
    @Test(arguments: [
        ("startup", "original", "43571:1800000000"),
        ("compact", "original", "43571:1800000000"),
        ("clear", "cleared", "43571:1800000000"),
        ("resume", "original", "43745:1800000009"),
        ("fork", "forked", "43844:1800000011"),
    ]) func decodesRecordedSessionStarts(source: String, sessionID: String, key: String) throws {
        let agentKey = AgentKey(rawValue: key)
        let data = Data("""
        {"hook_event_name":"SessionStart","source":"\(source)","session_id":"\(sessionID)",
         "transcript_path":"/fixture/\(sessionID).jsonl","cwd":"/fixture"}
        """.utf8)
        let event = try HookEvents.decode(data, agentKey: agentKey)

        let expected = AgentInstance(
            key: agentKey,
            agent: "claude",
            sessionID: sessionID,
            taskList: sessionID,
            transcriptPath: "/fixture/\(sessionID).jsonl"
        )
        #expect(event == (source == "clear" ? .cleared(expected) : .started(expected)))
    }

    @Test func usesLaunchMetadataWhenItIsAvailable() throws {
        let data = Data(#"{"hook_event_name":"SessionStart","session_id":"session","model":"claude-haiku-5-5"}"#.utf8)
        let event = try HookEvents.decode(data, agentKey: agentKey, version: "2.1.332", taskListID: "shared")

        #expect(event == .started(AgentInstance(
            key: agentKey, agent: "claude", sessionID: "session", taskList: "shared", version: "2.1.332"
        )))
    }

    @Test(arguments: [
        ("UserPromptSubmit", StatusSignal.promptSubmitted),
        ("PreToolUse", .toolStarted),
        ("PermissionRequest", .needsInput),
        ("StopFailure", .turnFinished),
        ("Stop", .turnFinished),
    ]) func mapsStatusHooks(eventName: String, signal: StatusSignal) throws {
        let data = Data(#"{"hook_event_name":"\#(eventName)","session_id":"original"}"#.utf8)
        let event = try HookEvents.decode(data, agentKey: agentKey)

        #expect(event == .signal(agentKey: agentKey, sessionID: "original", signal))
    }

    @Test func endsOnlyTheReportedSession() throws {
        let data = Data(#"{"hook_event_name":"SessionEnd","session_id":"original","reason":"clear"}"#.utf8)
        let event = try HookEvents.decode(data, agentKey: agentKey)

        #expect(event == .ended(agentKey: agentKey, sessionID: "original"))
    }

    @Test func postToolUseMarksWork() throws {
        let data = Data(#"{"hook_event_name":"PostToolUse","session_id":"original","tool_name":"TodoWrite"}"#.utf8)
        let event = try HookEvents.decode(data, agentKey: agentKey)

        #expect(event == .signal(agentKey: agentKey, sessionID: "original", .toolStarted))
    }

    @Test(arguments: [
        #"{"hook_event_name":"Stop"}"#,
        #"{"hook_event_name":"Stop","session_id":""}"#,
        #"{"hook_event_name":"Stop","session_id":42}"#,
    ]) func rejectsHooksWithoutAValidSessionID(payload: String) {
        #expect(throws: DecodingError.self) {
            try HookEvents.decode(Data(payload.utf8), agentKey: agentKey)
        }
    }
}
