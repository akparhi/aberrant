import Foundation
import AberrantCore
import AberrantUI
import SwiftUI
import Testing

struct ThemeHUDTests {
    @Test(arguments: [false, true])
    @MainActor
    func hudIsCentredInTheContentColumnBesideAnyOpenPanel(panelOpen: Bool) throws {
        let project = WorkspaceFixtures.aberrant.id
        let tab = Tab(id: TabID(rawValue: UUID()), project: project, content: .terminal(TerminalSession()))
        let state = WorkspaceState(
            projects: [WorkspaceFixtures.aberrant], tabs: [project: [tab]], selectedProject: project,
            selectedTab: [project: tab.id], panels: [project: PanelState(isOpen: panelOpen)],
            theme: WorkspaceFixtures.noctis, themes: ThemeCatalog.defaults
        )
        let scene = GalleryScene("theme-hud-probe", size: CGSize(width: 1440, height: 900)) { _ in
            WorkspaceRootView(
                state: state, config: WorkspaceFixtures.config, dispatch: { _ in }, onCommand: { _ in },
                showsThemeHUD: true, content: { Color.clear }, panel: { Color.clear.frame(width: 320) }
            )
        }
        let elements = try GalleryLayoutDump.render(scene, theme: .oldestHouse).layout.elements
        let hud = try #require(elements.first { $0.identifier == AccessibilityID.themeHUD })
        let contentTrailing = panelOpen ? 1440.0 - 320 : 1440
        #expect(hud.x == 288 + (contentTrailing - 288 - hud.width) / 2)
    }
}
