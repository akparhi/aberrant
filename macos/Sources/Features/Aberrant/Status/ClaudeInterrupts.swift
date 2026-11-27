import Combine
import Foundation
import os
import AberrantCore

/// Watches the transcript of every Claude instance a hook attached, and ends its turn when the user interrupts it.
/// Claude reports an interrupt through no hook; see `ClaudeInterrupt`.
@MainActor
final class ClaudeInterrupts {
    private struct Watched: Hashable {
        let tab: TabID
        let key: AgentKey
        let sessionID: String
        let transcript: String
    }

    private static let logger = Logger(subsystem: "com.aberrant", category: "claude-interrupts")
    private let store: WorkspaceStore
    private var watches: [Watched: Task<Void, Never>] = [:]
    private var state: AnyCancellable?

    init(store: WorkspaceStore) {
        self.store = store
        state = store.$state.receive(on: DispatchQueue.main).sink { [weak self] state in
            MainActor.assumeIsolated { self?.sync(state) }
        }
    }

    private func sync(_ state: WorkspaceState) {
        var current: Set<Watched> = []
        for tab in state.tabs.values.joined() {
            guard case .terminal(let session) = tab.content else { continue }
            for agent in session.agents where agent.agent == "claude" {
                guard let sessionID = agent.sessionID, let transcript = agent.transcriptPath else { continue }
                current.insert(Watched(tab: tab.id, key: agent.key, sessionID: sessionID, transcript: transcript))
            }
        }
        for (watched, task) in watches where !current.contains(watched) {
            task.cancel()
            watches[watched] = nil
        }
        for watched in current where watches[watched] == nil {
            watches[watched] = start(watched)
        }
    }

    private func start(_ watched: Watched) -> Task<Void, Never> {
        Task { [weak self] in
            let interrupts: AsyncStream<Void>
            do {
                interrupts = try ClaudeInterrupt.watch(URL(filePath: watched.transcript))
            } catch {
                // Claude makes a new project's transcript folder on its first write; the next state change retries.
                Self.logger.debug("Cannot watch a Claude transcript yet: \(error.localizedDescription, privacy: .public)")
                self?.watches[watched] = nil
                return
            }
            for await _ in interrupts {
                guard let self, self.watches[watched] != nil else { return }
                self.store.send(.signal(watched.tab, watched.key, .interrupted))
            }
        }
    }
}
