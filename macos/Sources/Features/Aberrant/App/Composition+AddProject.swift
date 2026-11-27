import Foundation
import os
import AberrantCore

extension Composition {
    private static let addProjectLogger = Logger(subsystem: "aberrant", category: "add-project")

    /// The folders the add-project popover offers beside the configured projects.
    func projectCandidates() -> [Project] {
        ProjectList.candidates(near: store.config.projects)
    }

    /// Selects the project at `folder`, first adding it to `aberrant.json` when the list lacks it. The reload runs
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

extension Composition {
    /// Deletes the folder's entry from `aberrant.json` and reloads, so the watcher's reload agrees with the store.
    func removeProject(at folder: URL) {
        do {
            try ProjectList.remove(folder, from: configDirectory)
            reloadConfig()
        } catch {
            Self.removeProjectLogger.error(
                "Could not remove \(folder.path, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private static let removeProjectLogger = Logger(subsystem: "aberrant", category: "add-project")
}
