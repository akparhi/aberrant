import Foundation
import os
import ResonantCore

/// The one owner of restore across launches. `workspace.json` holds the workspace window's tabs; the window
/// itself is not restorable, so AppKit restores only stock windows.
struct WorkspaceRestore {
    private static let logger = Logger(subsystem: "resonant", category: "restore")

    let file: URL

    init(paths: ResonantPaths) {
        file = paths.state.appendingPathComponent("workspace.json")
    }

    /// Overlays the saved workspace on the configured one and returns the effects that bring it back.
    /// Every terminal is recreated at launch; other kinds wait until selected, except the selected tab.
    /// File tabs whose file is gone are dropped. Diff tabs are checked when the document host loads them.
    func launch(_ configured: WorkspaceState) -> (state: WorkspaceState, effects: [Effect]) {
        let snapshot: WorkspaceSnapshot?
        do {
            snapshot = try WorkspaceSnapshot.load(from: file)
        } catch {
            Self.logger.error("Could not read \(file.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            snapshot = nil
        }
        guard let snapshot else { return (configured, []) }

        var state = snapshot.restore(into: configured)
        for project in state.projects {
            guard let tabs = state.tabs[project.id] else { continue }
            let kept = tabs.filter { Self.fileExists($0, in: project) }
            guard kept.count != tabs.count else { continue }
            state.tabs[project.id] = kept
            if !kept.contains(where: { $0.id == state.selectedTab[project.id] }) {
                state.selectedTab[project.id] = kept.first?.id
            }
        }

        let terminals = state.projects.flatMap { state.tabs[$0.id] ?? [] }.filter(\.isTerminal).map(\.id)
        var effects = terminals.map(Effect.materialize)
        if let project = state.selectedProject, let selected = state.selectedTab[project] {
            if !terminals.contains(selected) { effects.append(.materialize(selected)) }
            effects.append(.show(selected))
        }
        return (state, effects + [.persist])
    }

    /// Runs on every `persist` effect. A failed write keeps the previous file.
    func save(_ state: WorkspaceState) {
        do {
            try WorkspaceSnapshot(state).write(to: file)
        } catch {
            Self.logger.error("Could not write \(file.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func fileExists(_ tab: Tab, in project: Project) -> Bool {
        guard case .file(let path) = tab.content else { return true }
        guard FileManager.default.fileExists(atPath: project.cwd.appendingPathComponent(path.rawValue).path) else {
            logger.notice("Dropped the restored tab for \(path.rawValue, privacy: .public): the file is gone")
            return false
        }
        return true
    }
}

private extension Tab {
    var isTerminal: Bool {
        if case .terminal = content { return true }
        return false
    }
}
