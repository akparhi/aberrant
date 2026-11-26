import ResonantCore
import SwiftUI

extension GalleryScene {
    static let tabStripScenes: [GalleryScene] = [
        GalleryScene("tabstrip", size: CGSize(width: 820, height: 230)) { _ in
            TabStripGallery()
        },
    ]
}

private struct TabStripGallery: View {
    @Environment(\.chromeTheme) private var chrome

    private var tabs: [ResonantCore.Tab] {
        [
            tab(1, .terminal(TerminalSession(launcher: WorkspaceFixtures.claude.id)), title: "Claude · plan"),
            tab(2, .terminal(TerminalSession(launcher: WorkspaceFixtures.codex.id)), title: "Codex · review"),
            tab(3, .terminal(TerminalSession())),
            tab(4, .file(RepoPath(rawValue: "Sources/TabStripView.swift")), preview: true),
            tab(5, .file(RepoPath(rawValue: "README.md")), unsaved: true),
            tab(6, .pullRequest(WorkspaceFixtures.pullRequest), title: "Keep the workspace selection when notes reload"),
        ]
    }

    var body: some View {
        let tabs = tabs
        VStack(alignment: .leading, spacing: 10) {
            Text("Active, inactive, preview and unsaved")
            strip(Array(tabs.prefix(5)), selection: tabs[0].id)
            Text("Hover")
            TabItemView(tab: tabs[1], isSelected: false, isHovered: true, onSelect: {}, onClose: {})
            Text("Overflow")
            strip(tabs, selection: tabs[1].id)
                .frame(width: 360, alignment: .leading)
        }
        .font(.caption)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.background.swiftUIColor)
    }

    private func strip(_ tabs: [ResonantCore.Tab], selection: TabID) -> some View {
        TabStripView(tabs: tabs, selectedTab: selection, onSelect: { _ in }, onClose: { _ in }, onNewTab: {})
    }

    private func tab(_ number: UInt8, _ content: ResonantCore.TabContent, title: String? = nil,
                     preview: Bool = false, unsaved: Bool = false) -> ResonantCore.Tab {
        ResonantCore.Tab(
            id: TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))),
            project: WorkspaceFixtures.resonant.id, content: content, titleOverride: title,
            isPreview: preview, hasUnsavedEdits: unsaved
        )
    }
}
