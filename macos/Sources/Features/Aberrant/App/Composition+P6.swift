import Combine
import Foundation
import os
import AberrantCore
import AberrantUI
import SwiftUI

extension Composition {
    /// Wires notes: their control methods and the lower area's view.
    func wireP6() {
        let lower = LowerArea(store: store, notesRoot: AberrantPaths().data.deletingLastPathComponent())
        let tabProject: @Sendable (TabID) async -> ProjectID? = { [store] tab in await store.tab(tab)?.project }
        handlers.merge(NotesMethods.handlers(notes: lower.notes, project: tabProject)) { $1 }
        panelAreas.lower = { context in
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

/// The lower area's data: each project's scratchpad.
@MainActor
private final class LowerArea {
    let notes: NotesStore
    private var projectNotes: [ProjectID: ProjectNotes] = [:]
    private var registrations: [ProjectID: (cwd: URL, done: Task<Void, Never>)] = [:]
    private var subscription: AnyCancellable?

    init(store: WorkspaceStore, notesRoot: URL) {
        notes = NotesStore(applicationSupportDirectory: notesRoot)
        subscription = store.$state.sink { [weak self] state in self?.registerProjects(state.projects) }
    }

    func notes(for project: ProjectID) -> ProjectNotes {
        if let existing = projectNotes[project] { return existing }
        let created = ProjectNotes(store: notes, project: project, registered: registrations[project]?.done)
        projectNotes[project] = created
        return created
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
