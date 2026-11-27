import Testing
@testable import AberrantCore

@Suite struct StatusReducerTests {
    @Test(arguments: [false, true])
    func hookTurnTracksWorkAndAttention(visible: Bool) {
        let prompted = reduce(Activity(), .promptSubmitted, visible: visible)
        #expect(prompted == Activity(status: .working))

        let requested = reduce(prompted, .needsInput, visible: visible)
        #expect(requested == Activity(status: .needsInput, unread: !visible))

        let resumed = reduce(requested, .toolStarted, visible: visible)
        #expect(resumed == Activity(status: .working, unread: !visible))

        let finished = reduce(prompted, .turnFinished, visible: visible)
        #expect(finished == Activity(unread: !visible))
        #expect(reduce(finished, .turnFinished, visible: visible) == finished)
    }

    @Test func activityAfterAQuestionResumesWork() {
        let asked = reduce(Activity(status: .working), .needsInput, visible: true)
        #expect(reduce(asked, .promptSubmitted, visible: true).status == .working)
        #expect(reduce(asked, .toolStarted, visible: true).status == .working)
    }

    @Test func aTurnEndingWithSubagentsRunningStaysWorkingUntilTheLastStops() {
        let signals: [StatusSignal] = [.promptSubmitted, .subagentStarted, .subagentStarted, .turnFinished, .toolStarted]
        let running = signals.reduce(Activity()) { reduce($0, $1, visible: true) }
        #expect(running.status == .working)

        let oneLeft = reduce(running, .subagentStopped, visible: true)
        #expect(oneLeft.status == .working)
        #expect(reduce(oneLeft, .subagentStopped, visible: false) == Activity(unread: true))
    }

    @Test func subagentsThatFinishMidTurnLeaveTheTurnOpen() {
        let signals: [StatusSignal] = [.promptSubmitted, .subagentStarted, .subagentStopped, .subagentStopped]
        let done = signals.reduce(Activity()) { reduce($0, $1, visible: true) }
        #expect(done == Activity(status: .working))
        #expect(reduce(done, .turnFinished, visible: true) == Activity())
    }

    @Test func viewingAcknowledgesABellWithoutChangingProgress() {
        let started = reduce(Activity(), .progress(true), visible: false)
        #expect(started == Activity(status: .working))
        #expect(reduce(started, .bell, visible: true) == started)

        let rang = reduce(started, .bell, visible: false)
        #expect(rang == Activity(status: .working, unread: true))
        #expect(reduce(rang, .bell, visible: false) == rang)
        #expect(reduce(rang, .viewed, visible: true) == started)
        #expect(reduce(rang, .progress(false), visible: false) == Activity(unread: true))
    }

    @Test func agentStatusesTakePrecedenceOverPassiveActivity() {
        var session = TerminalSession()
        session.applyPassiveSignal(.progress(true), visible: false)
        #expect(session.effectiveStatus == .working)

        session.agents = [AgentInstance(key: AgentKey(rawValue: "claude"), agent: "claude")]
        #expect(session.effectiveStatus == .idle)
        session.applyPassiveSignal(.progress(false), visible: false)
        session.applyPassiveSignal(.bell, visible: false)
        #expect(session.passive == Activity(status: .working))

        session.agents[0].activity = reduce(session.agents[0].activity, .needsInput, visible: false)
        session.agents.append(AgentInstance(
            key: AgentKey(rawValue: "codex"), agent: "codex", activity: Activity(status: .working)
        ))
        #expect(session.effectiveStatus == .needsInput)
    }

    @Test func explicitDetailIsReplacedWhenTheStatusChanges() {
        let signal = StatusSignal.setStatus(.working, detail: "Running tests")
        let reported = reduce(Activity(), signal, visible: true)
        #expect(reported == Activity(status: .working, detail: "Running tests"))
        #expect(reduce(reported, signal, visible: true) == reported)
        #expect(reduce(reported, .setStatus(.working, detail: nil), visible: true) == Activity(status: .working))
        #expect(reduce(reported, .processExited, visible: true) == Activity())
    }
}
