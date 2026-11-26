import ResonantCore
import ResonantEditor
import SwiftUI

extension GalleryScene {
    static let panelScenes: [GalleryScene] = [
        GalleryScene("panel-stubs", size: CGSize(width: 940, height: 400)) { theme in
            PanelStubsGallery(syntax: theme.syntax)
        },
    ]
}

private struct PanelStubsGallery: View {
    let syntax: SyntaxTheme
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                panel
                ChangesListView(worktree: GitFixtures.worktree, status: GitFixtures.status)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(chrome.surface.swiftUIColor)
            }
            .frame(width: 300)

            VStack(spacing: 12) {
                FileTabView(document: GitFixtures.document) {
                    FixtureEditor(
                        text: .constant(GitFixtures.document.text), theme: syntax, viewState: .constant(.init())
                    )
                }
                DiffTabView(diff: GitFixtures.unstagedDiff)
                DiffTabView(diff: GitFixtures.stagedDiff, layout: .split)
            }
        }
        .padding(12)
        .background(chrome.raised.swiftUIColor)
    }

    private var panel: some View {
        let state = PanelState(isOpen: true, width: 300)
        let changedPaths = Set((GitFixtures.status.staged + GitFixtures.status.unstaged).map(\.path))
        return RightPanelView(state: state) { isCollapsed in
            VStack(alignment: .leading, spacing: 0) {
                AreaModeBar(options: [(.files, "Files", nil), (.changes, "Changes", "\(changedPaths.count)")],
                            selection: state.upper)
                PanelLoader(isCollapsed: isCollapsed) {
                    FileTreeView(paths: changedPaths.sorted { $0.rawValue < $1.rawValue })
                }
            }
        } lower: { isCollapsed in
            VStack(alignment: .leading, spacing: 0) {
                AreaModeBar(options: [(.todos, "Todos", nil), (.notes, "Notes", nil)], selection: state.lower)
                PanelLoader(isCollapsed: isCollapsed) {
                    Text("No session selected")
                        .font(.callout)
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                        .padding(10)
                }
            }
        }
    }
}

private struct FixtureEditor: EditorInterface {
    @Binding private var text: String
    private let theme: SyntaxTheme

    init(text: Binding<String>, theme: SyntaxTheme, viewState: Binding<EditorViewState>) {
        self._text = text
        self.theme = theme
    }

    var body: some View {
        Text(text)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(theme.foreground.swiftUIColor)
    }
}
