import ResonantCore
import ResonantUI
import SwiftUI

/// The right panel's area views and the counts its segmented controls show. Features register a view per mode
/// from their `wire…` function, and publish counts whenever their data changes. A mode with no view shows its
/// control row over an empty area.
@MainActor
final class PanelAreas: ObservableObject {
    var upper: [UpperMode: (PanelAreaContext) -> AnyView] = [:]
    var lower: [LowerMode: (PanelAreaContext) -> AnyView] = [:]
    /// Shown on the Changes segment.
    @Published var changedFileCount: [ProjectID: Int] = [:]
    /// The active session's list, whose progress the Todos segment shows.
    @Published var todos: [ProjectID: TodoSourceState] = [:]
}

/// What an area's view gets from the panel. A collapsed area shows only its control row, so wrap the rest in
/// `PanelLoader`. Every mode draws `panelHeaderRow()` alone in the header row; mode tools go in a row at the top of the content.
struct PanelAreaContext {
    let project: ProjectID
    let isCollapsed: Bool
    let controls: AnyView
}

extension Composition {
    func wirePanel() {
        panel = AnyView(PanelHost(store: store, areas: panelAreas))
    }
}

private struct PanelHost: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var areas: PanelAreas

    var body: some View {
        if let project = store.state.selectedProject {
            let state = store.state.panels[project] ?? PanelState()
            RightPanelView(
                state: state,
                onSplitChange: { store.send(.setPanelSplit(project, $0)) },
                onCollapseChange: { store.send(.setAreaCollapsed(project, $0, $1)) },
                upper: { collapsed in
                    let controls = AreaModeBar(
                        workspace: store.state, project: project, changedFileCount: areas.changedFileCount[project]
                    ) { store.send(.setUpperMode(project, $0)) }
                    area(areas.upper[upperMode(state, project)],
                         PanelAreaContext(project: project, isCollapsed: collapsed, controls: AnyView(controls)))
                },
                lower: { collapsed in
                    let controls = AreaModeBar(selection: state.lower, todos: areas.todos[project] ?? .empty) {
                        store.send(.setLowerMode(project, $0))
                    }
                    area(areas.lower[state.lower],
                         PanelAreaContext(project: project, isCollapsed: collapsed, controls: AnyView(controls)))
                }
            )
        }
    }

    @ViewBuilder
    private func area(_ view: ((PanelAreaContext) -> AnyView)?, _ context: PanelAreaContext) -> some View {
        if let view {
            view(context)
        } else {
            context.controls.panelHeaderRow()
        }
    }

    /// The saved mode, unless the active session has lost the PRs segment; `AreaModeBar` selects Files then too.
    private func upperMode(_ state: PanelState, _ project: ProjectID) -> UpperMode {
        availableUpperModes(store.state, project).contains(state.upper) ? state.upper : .files
    }
}
