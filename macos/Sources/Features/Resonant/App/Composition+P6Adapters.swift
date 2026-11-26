import Combine
import Darwin
import Foundation
import ResonantCore

/// The Claude and Codex lists of the tab the panel shows, read from the agents' own files. Files are watched only
/// while the panel is open with its lower area expanded, and only for that one tab.
@MainActor
final class AgentTodos {
    struct States: Equatable {
        var claude = TodoSourceState.unavailable
        var codex = TodoSourceState.unavailable
    }

    /// Called after a source changes the shown tab's states.
    var onChange: () -> Void = {}
    private let host: SessionHost
    private let claudeHome: URL
    private var shown: ShownTab?
    private var subscription: AnyCancellable?

    init(store: WorkspaceStore, host: SessionHost, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.host = host
        claudeHome = Self.claudeHome(environment)
        subscription = store.$state.sink { [weak self] in self?.update($0) }
    }

    /// Nil for a tab the panel does not show.
    func states(for tab: TabID) -> States? {
        shown?.tab == tab ? shown?.states : nil
    }

    private func update(_ state: WorkspaceState) {
        guard let tab = Self.shownTab(state), case .terminal(let session) = tab.content else {
            shown = nil
            return
        }
        if shown?.tab != tab.id {
            shown = ShownTab(tab: tab.id, claudeHome: claudeHome) { [weak self] in self?.onChange() }
        }
        shown?.update(session, foreground: { [host] in Self.foregroundProcesses(host.surfaces(of: tab.id)) })
    }

    /// The panel's active session (D36), so a file tab keeps its terminal's lists. The Todos segment counts the list
    /// while Notes is shown, so the sources live while the lower area is expanded.
    private static func shownTab(_ state: WorkspaceState) -> Tab? {
        guard let project = state.selectedProject, let panel = state.panels[project], panel.isOpen,
              !panel.collapsed.contains(.lower), let id = activeSession(state, project) else { return nil }
        return state.tabs[project]?.first { $0.id == id }
    }

    /// An isolated instance (`RESONANT_HOME`) never reads the user's real Claude files.
    private static func claudeHome(_ environment: [String: String]) -> URL {
        if let home = environment["RESONANT_HOME"], home.hasPrefix("/") {
            return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("claude", isDirectory: true)
        }
        if let home = environment["CLAUDE_CONFIG_DIR"], home.hasPrefix("/") {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }

    /// Every member of each split's foreground process group. The group leader is the launcher, not Claude.
    private static func foregroundProcesses(_ surfaces: [Ghostty.SurfaceView]) -> [ForegroundProcess] {
        let groups = Set(surfaces.compactMap { $0.surfaceModel?.foregroundPID.flatMap(pid_t.init(exactly:)) })
        return groups.flatMap { group -> [ForegroundProcess] in
            let needed = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), nil, 0)
            // Room for members that start between the two calls.
            var pids = [pid_t](repeating: 0, count: Int(max(needed, 0)) / MemoryLayout<pid_t>.size + 16)
            let bytes = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            return pids.prefix(Int(max(bytes, 0)) / MemoryLayout<pid_t>.size).filter { $0 > 0 }.compactMap { pid in
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout<proc_bsdinfo>.size)
                guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
                let start = Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
                return ForegroundProcess(pid: pid, startTime: lstart.string(from: start))
            }
        }
    }

    /// `ps -o lstart`, the form Claude writes to `procStart`.
    private static let lstart: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter
    }()
}

/// The sources of the one shown tab. Dropping it stops every watcher and tail it started.
@MainActor
private final class ShownTab {
    enum ClaudeTarget: Equatable {
        case none
        case blocked(TodoSourceState)
        case mapped(TodoFeed.Session)
    }

    enum CodexTarget: Equatable {
        case none
        case blocked(TodoSourceState)
        /// A nil version is read from the rollout's `session_meta`, since Codex's hook does not report one.
        case rollout(URL, version: String?)
    }

    let tab: TabID
    private(set) var states = AgentTodos.States()
    private let claudeHome: URL
    private let changed: () -> Void
    private let feed = TodoFeed(observe: ClaudeFiles.observe)
    private let bindings: AsyncStream<TodoFeed.Binding>.Continuation
    private var tasks: [Task<Void, Never>] = []
    private var codex: (target: CodexTarget, task: Task<Void, Never>?) = (.none, nil)
    /// Watches `sessions/` and samples the foreground group while the tab has no hooked Claude, so a session started
    /// without hooks maps by pid.
    private var sessions: (records: [ClaudeFiles.SessionRecord], tasks: [Task<Void, Never>])?
    private var latest: (session: TerminalSession, foreground: () -> [ForegroundProcess])?

    init(tab: TabID, claudeHome: URL, changed: @escaping () -> Void) {
        self.tab = tab
        self.claudeHome = claudeHome
        self.changed = changed
        let (stream, bindings) = AsyncStream<TodoFeed.Binding>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.bindings = bindings
        // One consumer applies bindings in order. Cancelling it hides the feed and drops any binding still queued.
        tasks.append(Task { [feed] in
            for await binding in stream where !Task.isCancelled { await feed.setBinding(binding) }
            await feed.setBinding(.hidden)
        })
        tasks.append(Task { [weak self, feed] in
            for await snapshot in feed.updates { self?.set(\.claude, snapshot.state) }
        })
    }

    deinit {
        tasks.forEach { $0.cancel() }
        codex.task?.cancel()
        sessions?.tasks.forEach { $0.cancel() }
    }

    func update(_ session: TerminalSession, foreground: @escaping () -> [ForegroundProcess]) {
        latest = (session, foreground)
        let hooked = session.agents.filter { $0.agent == "claude" && $0.sessionID != nil }
        watchSessions(hooked.isEmpty)
        switch claudeTarget(hooked, foreground: foreground) {
        case .none: bindings.yield(.unavailable)
        case .blocked(let state): bindings.yield(state == .ambiguous ? .ambiguous : .unsupported)
        // Reapplied on every change, so a task directory created late replaces the transcript.
        case .mapped(let mapped): bindings.yield(.mapped(mapped))
        }
        updateCodex(codexTarget(session.agents.filter { $0.agent == "codex" }))
    }

    private func claudeTarget(_ hooked: [AgentInstance], foreground: () -> [ForegroundProcess]) -> ClaudeTarget {
        let claims: [SessionClaim]
        var version: String?, generation = 0, transcript: URL?
        if hooked.isEmpty {
            guard let records = sessions?.records, !records.isEmpty,
                  let id = SessionPidFallback.sessionID(group: foreground(), records: records.map(\.record)),
                  let record = records.first(where: { $0.record.sessionId == id }) else { return .none }
            claims = [SessionClaim(sessionID: id, directory: record.cwd ?? "", mapping: .pid)]
            version = record.version
            transcript = record.cwd.map { claudeHome.appending(path: "projects/\(ClaudeFiles.projectSlug($0))/\(id).jsonl") }
        } else {
            claims = hooked.map {
                SessionClaim(sessionID: $0.sessionID ?? "", taskListID: $0.taskList, directory: "", mapping: .hook)
            }
        }
        guard case .mapped(let id, let directory) = SessionIdentity.resolve(claims) else { return .blocked(.ambiguous) }
        if let instance = hooked.first(where: { $0.sessionID == id }) {
            version = instance.version
            generation = instance.generation
            transcript = instance.transcriptPath.map { URL(fileURLWithPath: $0) }
        }
        // A hooked transcript sits at `<home>/projects/<slug>/<id>.jsonl`, which names the home Claude really uses.
        let home = transcript.map { $0.deletingLastPathComponent().deletingLastPathComponent() }
            .flatMap { $0.lastPathComponent == "projects" ? $0.deletingLastPathComponent() : nil } ?? claudeHome
        if let blocked = AgentVersionGate.recorded.blockedState(for: .claude, version: version) { return .blocked(blocked) }
        return .mapped(TodoFeed.Session(
            sessionID: id, generation: generation,
            taskDirectory: home.appending(path: "tasks/\(directory)", directoryHint: .isDirectory),
            transcript: transcript
        ))
    }

    private func codexTarget(_ instances: [AgentInstance]) -> CodexTarget {
        guard let instance = instances.first else { return .none }
        guard instances.count == 1 else { return .blocked(.ambiguous) }
        if instance.version != nil, let blocked = AgentVersionGate.recorded.blockedState(for: .codex, version: instance.version) {
            return .blocked(blocked)
        }
        return instance.transcriptPath.map { .rollout(URL(fileURLWithPath: $0), version: instance.version) } ?? .none
    }

    private func updateCodex(_ target: CodexTarget) {
        guard target != codex.target else { return }
        codex.task?.cancel()
        codex = (target, nil)
        switch target {
        case .none: set(\.codex, .unavailable)
        case .blocked(let state): set(\.codex, state)
        case .rollout(let url, let known):
            set(\.codex, .loading)
            codex.task = Task { [weak self] in
                var version = known
                if version == nil { version = await ClaudeFiles.codexVersion(url) }
                guard !Task.isCancelled else { return }
                if let blocked = AgentVersionGate.recorded.blockedState(for: .codex, version: version) {
                    self?.set(\.codex, blocked)
                    return
                }
                for await list in ClaudeFiles.tail(url, parse: { try CodexPlan.parse(rollout: $0) }) {
                    self?.set(\.codex, list.map { .available($0) } ?? .empty)
                }
            }
        }
    }

    private func watchSessions(_ needed: Bool) {
        guard needed != (sessions != nil) else { return }
        sessions?.tasks.forEach { $0.cancel() }
        sessions = nil
        guard needed else { return }
        let directory = claudeHome.appending(path: "sessions", directoryHint: .isDirectory)
        let records = Task { [weak self] in
            for await records in ClaudeFiles.sessionRecords(directory) {
                guard let self, self.sessions != nil else { return }
                self.sessions?.records = records
                self.refresh()
            }
        }
        // Suspending or resuming Claude changes the foreground group and writes no record.
        // yagni: a 1 s poll of one tab's group; a kqueue proc watch if P6-09b's idle budget counts the wakeups.
        let foreground = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.refresh()
            }
        }
        sessions = ([], [records, foreground])
    }

    private func refresh() {
        if let latest { update(latest.session, foreground: latest.foreground) }
    }

    private func set(_ source: WritableKeyPath<AgentTodos.States, TodoSourceState>, _ state: TodoSourceState) {
        guard states[keyPath: source] != state else { return }
        states[keyPath: source] = state
        changed()
    }
}

/// Reads Claude and Codex files off the main actor.
private enum ClaudeFiles {
    struct SessionRecord: Sendable {
        let record: ClaudeSessionRecord
        let version: String?
        let cwd: String?
    }

    private struct RecordDetails: Decodable {
        let version: String?
        let cwd: String?
    }

    /// yagni: a 250 ms poll of one file; a vnode source if P6-09b's idle budget counts the wakeups.
    private static let pollInterval = Duration.milliseconds(250)

    @Sendable static func observe(_ session: TodoFeed.Session, _ source: TodoFeed.Source) -> TodoFeed.Observation {
        let (updates, output) = AsyncStream<TodoFeed.Snapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task {
            switch source {
            case .taskFiles(let directory):
                await taskFiles(directory, transcript: session.transcript, into: output)
            case .transcript(let url):
                await transcriptLists(url, into: output)
            }
            output.finish()
        }
        return TodoFeed.Observation(updates: updates, stop: { task.cancel() })
    }

    private static func transcriptLists(_ url: URL, into output: AsyncStream<TodoFeed.Snapshot>.Continuation) async {
        let lists = tail(url) { try ClaudeTranscriptTodos.parse(parent: $0).parent }
        for await list in lists { output.yield(TodoFeed.Snapshot(state: list.map { .available($0) } ?? .empty)) }
    }

    /// While the directory is gone, shows what the feed would choose afresh, so its rows never outlive it. The feed
    /// keeps this source selected, so the files show again here when the directory returns.
    private static func taskFiles(
        _ directory: URL, transcript: URL?, into output: AsyncStream<TodoFeed.Snapshot>.Continuation
    ) async {
        var fallback: Task<Void, Never>?
        defer { fallback?.cancel() }
        do {
            for try await snapshot in ClaudeTaskWatcher(directory: directory).updates() {
                guard case .present(let files) = snapshot else {
                    if fallback == nil {
                        fallback = Task {
                            if let transcript {
                                await transcriptLists(transcript, into: output)
                            } else {
                                output.yield(TodoFeed.Snapshot(state: .unavailable))
                            }
                        }
                    }
                    continue
                }
                fallback?.cancel()
                await fallback?.value
                fallback = nil
                // A file caught mid-write fails to parse and is read again on its next event.
                let items = files.compactMap { try? ClaudeTaskFiles.parse(Data(contentsOf: $0)) }.sorted {
                    ($0.id.count, $0.id) < ($1.id.count, $1.id)
                }
                output.yield(TodoFeed.Snapshot(state: items.isEmpty ? .empty : .available(TodoList(source: .claude, items: items))))
            }
        } catch {}
    }

    /// The latest list in a growing JSONL file, read from its last offset. A batch that fails to parse keeps the
    /// previous list.
    static func tail(_ url: URL, parse: @escaping @Sendable (Data) throws -> TodoList?) -> AsyncStream<TodoList?> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let task = Task {
                var file = JSONLTail(url: url)
                var latest: TodoList?
                var first = true
                while !Task.isCancelled {
                    if let batch = try? file.read() {
                        var next = batch.didReset ? nil : latest
                        if !batch.records.isEmpty, let list = try? parse(batch.records) { next = list }
                        if first || next != latest { output.yield(next) }
                        latest = next
                        first = false
                    }
                    try? await Task.sleep(for: pollInterval)
                }
                output.finish()
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    /// The `cli_version` of the rollout's first record, `session_meta`. Waits for Codex to write that record.
    static func codexVersion(_ rollout: URL) async -> String? {
        while !Task.isCancelled {
            if let line = firstLine(rollout) {
                let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
                return (record?["payload"] as? [String: Any])?["cli_version"] as? String
            }
            try? await Task.sleep(for: pollInterval)
        }
        return nil
    }

    /// Nil until the file holds a whole first line. `session_meta` can carry long instructions, so it reads up to 4 MB.
    private static func firstLine(_ url: URL) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var data = Data()
        while data.count < 4 * 1024 * 1024, let chunk = try? file.read(upToCount: 64 * 1024), !chunk.isEmpty {
            if let newline = chunk.firstIndex(of: 0x0A) { return data + chunk[..<newline] }
            data.append(chunk)
        }
        return nil
    }

    static func sessionRecords(_ directory: URL) -> AsyncStream<[SessionRecord]> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let task = Task {
                do {
                    for try await snapshot in ClaudeTaskWatcher(directory: directory).updates() {
                        guard case .present(let files) = snapshot else {
                            output.yield([])
                            continue
                        }
                        output.yield(files.compactMap { url in
                            guard let data = try? Data(contentsOf: url), let record = try? SessionPidFallback.parse(data) else { return nil }
                            let details = try? JSONDecoder().decode(RecordDetails.self, from: data)
                            return SessionRecord(record: record, version: details?.version, cwd: details?.cwd)
                        })
                    }
                } catch {}
                output.finish()
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    /// Claude names a project's transcript directory after its path, with every other character a dash.
    static func projectSlug(_ cwd: String) -> String {
        String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }
}
