import Foundation


public enum Effect: Equatable, Sendable {
    case materialize(TabID)
    case discard(TabID)
    case show(TabID)
    case hide(TabID)
    case confirmDiscardEdits(TabID)
    case applyTheme(ThemePair)
    case notify(TabID, title: String, body: String)
    case persist
    /// Run the index update in git, then refresh the project's Changes list.
    case setStaged(ProjectID, [GitChange], staged: Bool)
    /// Delete the project at this folder from `aberrant.json`; the folder itself stays on disk.
    case forgetProject(URL)
}
