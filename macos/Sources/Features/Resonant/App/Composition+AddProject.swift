import Foundation
import os
import ResonantCore

extension Composition {
    private static let addProjectLogger = Logger(subsystem: "resonant", category: "add-project")

    /// The folders the add-project popover offers beside the configured projects.
    func projectCandidates() -> [Project] {
        ProjectList.candidates(near: store.config.projects)
    }

    /// Selects the project at `folder`, first adding it to `resonant.json` when the list lacks it. The reload runs
    /// here rather than on the file watcher, so the new project exists before it is selected.
    func addProject(at folder: URL) {
        do {
            let id = try ProjectList.add(ProjectList.candidate(at: folder), to: configDirectory)
            reloadConfig()
            store.send(.selectProject(id))
        } catch {
            Self.addProjectLogger.error(
                "Could not add \(folder.path, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}
