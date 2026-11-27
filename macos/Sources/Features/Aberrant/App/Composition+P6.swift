import Combine
import Foundation
import os
import AberrantCore
import AberrantUI
import SwiftUI

extension Composition {
    /// Wires published todos and notes: their control methods, and the lower area's Todos and Notes views.
    func wireP6() {
        let lower = LowerArea(store: store, areas: panelAreas, agents: AgentTodos(store: store, host: controller.host),
                              notesRoot: AberrantPaths().data.deletingLastPathComponent())
        let tabProject: @Sendable (TabID) async -> ProjectID? = { [store] tab in await store.tab(tab)?.project }

        for (method, handler) in TodosMethods.handlers(store: lower.todos) {
            handlers[method] = { method, params, scope in
                let reply = try await handler(method, params, scope)
                if case .tab(let tab) = scope { await lower.refreshTodos(tab) }
                return reply
            }
        }
        handlers.merge(NotesMethods.handlers(notes: lower.notes, project: tabProject)) { $1 }
        if let hook = handlers[.hookEvent] {
            handlers[.hookEvent] = { method, params, scope in
                let reply = try await hook(method, params, scope)
                if case .tab(let tab) = scope, let cleared = LowerArea.clearedAgent(params) {
                    await lower.agentEvent(.cleared(cleared), tab: tab)
                }
                return reply
            }
        }
        effectObservers.append { effect in
            if case .discard(let tab) = effect { lower.tabClosed(tab) }
        }

        panelAreas.lower[.todos] = { [store, panelAreas] context in
            AnyView(VStack(spacing: 0) {
                context.controls.panelHeaderRow()
                PanelLoader(isCollapsed: context.isCollapsed) {
                    let session = LowerArea.session(store.state, context.project)
                    TodosView(sessionTitle: session.title, launcher: session.launcher,
                              state: panelAreas.todos[context.project] ?? .unavailable)
                }
            })
        }
        panelAreas.lower[.notes] = { context in
            AnyView(VStack(spacing: 0) {
                context.controls.panelHeaderRow()
                PanelLoader(isCollapsed: context.isCollapsed) {
                    NotesArea(notes: lower.notes(for: context.project))
                }
            })
        }
    }
}

private let lowerAreaLog = Logger(subsystem: "aberrant", category: "lower-area")

/// The lower area's data: each tab's published todo list and each project's scratchpad. It publishes the selected
/// tab's todos, chosen among the published list and the agents' files, to `PanelAreas.todos`, which the Todos segment
/// and view read.
@MainActor
private final class LowerArea {
    /// The source of truth for published lists; `published` mirrors it on the main actor for the views.
    let todos = PublishedTodoStore()
    let notes: NotesStore
    private let store: WorkspaceStore
    private let areas: PanelAreas
    private let agents: AgentTodos
    private var published: [TabID: TodoList] = [:]
    private var projectNotes: [ProjectID: ProjectNotes] = [:]
    private var registrations: [ProjectID: (cwd: URL, done: Task<Void, Never>)] = [:]
    private var subscription: AnyCancellable?

    init(store: WorkspaceStore, areas: PanelAreas, agents: AgentTodos, notesRoot: URL) {
        self.store = store
        self.areas = areas
        self.agents = agents
        notes = NotesStore(applicationSupportDirectory: notesRoot)
        subscription = store.$state.sink { [weak self] state in
            self?.registerProjects(state.projects)
            self?.publishTodos(state)
        }
        agents.onChange = { [weak self] in
            guard let self else { return }
            publishTodos(self.store.state)
        }
    }

    func refreshTodos(_ tab: TabID) async {
        published[tab] = await todos.list(for: tab)
        publishTodos(store.state)
    }

    func agentEvent(_ event: AgentEvent, tab: TabID) async {
        await todos.agentEvent(event, for: tab)
        await refreshTodos(tab)
    }

    func tabClosed(_ tab: TabID) {
        published[tab] = nil
        Task { await todos.tabClosed(tab) }
    }

    func notes(for project: ProjectID) -> ProjectNotes {
        if let existing = projectNotes[project] { return existing }
        let created = ProjectNotes(store: notes, project: project, registered: registrations[project]?.done)
        projectNotes[project] = created
        return created
    }

    /// The panel's active session (D36), named as its tab is, for the Todos caption.
    static func session(_ state: WorkspaceState, _ project: ProjectID) -> (title: String, launcher: LauncherID?) {
        guard let id = activeSession(state, project), let tab = state.tabs[project]?.first(where: { $0.id == id }),
              case .terminal(let session) = tab.content else { return ("No session", nil) }
        return (tab.titleOverride ?? session.launcher?.rawValue ?? "zsh", session.launcher)
    }

    /// A Claude `SessionStart` from `/clear` starts a new session, whose list the old one must not outlive.
    nonisolated static func clearedAgent(_ params: JSONRPC.Value?) -> AgentInstance? {
        guard case .object(let fields) = params, fields["agent"] == .string("claude"),
              fields["event"] == .string("SessionStart"), fields["source"] == .string("clear"),
              case .string(let key) = fields["agent_key"] else { return nil }
        return AgentInstance(key: AgentKey(rawValue: key), agent: "claude")
    }

    private func publishTodos(_ state: WorkspaceState) {
        var next: [ProjectID: TodoSourceState] = [:]
        for project in state.projects {
            let tab = activeSession(state, project.id)
            let list = tab.flatMap { published[$0] }
            let files = tab.flatMap(agents.states) ?? AgentTodos.States()
            next[project.id] = TodoSourceSelector(
                published: list.map { .available($0) } ?? .unavailable, claude: files.claude, codex: files.codex
            ).select()
        }
        if next != areas.todos { areas.todos = next }
    }

    /// Notes calls from the socket can arrive before the area is shown, so every project is registered up front.
    private func registerProjects(_ projects: [Project]) {
        for project in projects where registrations[project.id]?.cwd != project.cwd {
            let isGit = FileManager.default.fileExists(atPath: project.cwd.appendingPathComponent(".git").path)
            let previous = registrations[project.id]?.done
            registrations[project.id] = (project.cwd, Task { [notes] in
                await previous?.value
                do {
                    try await notes.register(projectID: project.id, directory: project.cwd, isGitRepository: isGit)
                } catch {
                    lowerAreaLog.error("Notes for \(project.id.rawValue, privacy: .public) kept their old file: \(error)")
                }
            })
        }
    }
}

/// One project's scratchpad as the editor shows it. Edits reach the store in order; a state from the store replaces
/// the text only when no edit is still on its way, so a late echo never undoes a keystroke.
@MainActor
private final class ProjectNotes: ObservableObject {
    @Published private(set) var content = ""
    @Published private(set) var saveState = NotesView.SaveState.saved
    private var pendingEdits = 0
    private let edits: AsyncStream<String>.Continuation

    init(store: NotesStore, project: ProjectID, registered: Task<Void, Never>?) {
        let (stream, edits) = AsyncStream<String>.makeStream()
        self.edits = edits
        Task { [weak self] in
            await registered?.value
            do {
                for await state in try await store.states(projectID: project) { self?.adopt(state) }
            } catch {
                lowerAreaLog.error("Notes could not load: \(error)")
            }
        }
        Task { [weak self] in
            for await text in stream {
                try? await store.editDraft(projectID: project, content: text)
                self?.pendingEdits -= 1
            }
        }
    }

    func edit(_ text: String) {
        content = text
        pendingEdits += 1
        edits.yield(text)
    }

    private func adopt(_ state: NotesStore.State) {
        saveState = switch state.saveState {
        case .saved: .saved
        case .unsaved: .unsaved
        case .conflict: .conflict
        }
        if pendingEdits == 0, state.document.content != content { content = state.document.content }
    }
}

private struct NotesArea: View {
    @ObservedObject var notes: ProjectNotes

    var body: some View {
        NotesView(content: Binding(get: { notes.content }, set: { notes.edit($0) }), saveState: notes.saveState)
    }
}
