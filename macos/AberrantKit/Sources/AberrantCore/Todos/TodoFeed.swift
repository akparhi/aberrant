import Foundation

/// Owns the selected Claude source for one Todos view.
public actor TodoFeed {
    public struct Session: Equatable, Sendable {
        public let sessionID: String
        public let generation: Int
        public let taskDirectory: URL
        public let transcript: URL?

        public init(sessionID: String, generation: Int, taskDirectory: URL, transcript: URL?) {
            self.sessionID = sessionID
            self.generation = generation
            self.taskDirectory = taskDirectory
            self.transcript = transcript
        }
    }

    public enum Binding: Sendable {
        case hidden
        case unavailable
        case ambiguous
        case unsupported
        case mapped(Session)
    }

    public enum Source: Equatable, Sendable {
        case taskFiles(URL)
        case transcript(URL)
    }

    public struct Snapshot: Equatable, Sendable {
        public let state: TodoSourceState
        public let subagents: [ClaudeTranscriptTodos.SubagentList]

        public init(state: TodoSourceState) {
            self.state = state
            self.subagents = []
        }

        public init(transcript: ClaudeTranscriptTodos.Snapshot) {
            if let parent = transcript.parent, !parent.items.isEmpty {
                self.state = .available(parent)
            } else {
                self.state = .empty
            }
            self.subagents = transcript.subagents
        }
    }

    public struct Observation: Sendable {
        fileprivate let updates: AsyncStream<Snapshot>
        fileprivate let stop: @Sendable () -> Void

        /// `stop` releases the source before returning, so two sources never overlap.
        public init(updates: AsyncStream<Snapshot>, stop: @escaping @Sendable () -> Void) {
            self.updates = updates
            self.stop = stop
        }
    }

    private enum Selection: Equatable, Sendable {
        case idle(TodoSourceState)
        case watching(Session, Source)
    }

    private struct Active {
        let task: Task<Void, Never>
        let stop: @Sendable () -> Void
    }

    /// A single consumer receives the latest snapshot. Set the binding to `.hidden` when the view closes.
    public nonisolated let updates: AsyncStream<Snapshot>
    private let output: AsyncStream<Snapshot>.Continuation
    private let observe: @Sendable (Session, Source) -> Observation
    private var selection = Selection.idle(.unavailable)
    private var active: Active?

    public init(observe: @escaping @Sendable (Session, Source) -> Observation) {
        (updates, output) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.observe = observe
        output.yield(Snapshot(state: .unavailable))
    }

    deinit {
        active?.task.cancel()
        active?.stop()
        output.finish()
    }

    /// Reapplying the binding checks for a directory created or removed since the last selection.
    public func setBinding(_ binding: Binding) {
        let next = Self.select(binding)
        guard selection != next || active == nil && isWatching(next) else { return }
        stopObservation()
        selection = next
        switch next {
        case .idle(let state):
            output.yield(Snapshot(state: state))
        case .watching(let session, let source):
            output.yield(Snapshot(state: .loading))
            let observation = observe(session, source)
            let task = Task { [weak self] in
                for await snapshot in observation.updates {
                    await self?.publish(snapshot)
                }
                await self?.sourceEnded()
            }
            active = Active(task: task, stop: observation.stop)
        }
    }

    private func publish(_ snapshot: Snapshot) {
        if !Task.isCancelled { output.yield(snapshot) }
    }

    private func sourceEnded() {
        if !Task.isCancelled { stopObservation() }
    }

    private func stopObservation() {
        let previous = active
        active = nil
        previous?.task.cancel()
        previous?.stop()
    }

    private func isWatching(_ selection: Selection) -> Bool {
        if case .watching = selection { return true }
        return false
    }

    private static func select(_ binding: Binding) -> Selection {
        switch binding {
        case .hidden, .unavailable: .idle(.unavailable)
        case .ambiguous: .idle(.ambiguous)
        case .unsupported: .idle(.unsupported)
        case .mapped(let session):
            taskSource(for: session)
        }
    }

    private static func taskSource(for session: Session) -> Selection {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: session.taskDirectory.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return .watching(session, .taskFiles(session.taskDirectory))
        }
        if let transcript = session.transcript {
            return .watching(session, .transcript(transcript))
        }
        return .idle(.unavailable)
    }
}
