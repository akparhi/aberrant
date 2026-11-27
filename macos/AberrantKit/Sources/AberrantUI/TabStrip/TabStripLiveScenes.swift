import AppKit
import AberrantCore
import SwiftUI

extension GalleryScene {
    static let tabStripLiveScenes: [GalleryScene] = [
        GalleryScene("tabstrip-live", size: CGSize(width: 820, height: 150)) { _ in
            TabStripLiveGallery()
        },
    ]

    static let tabStripLiveTabs: [AberrantCore.Tab] = [
        liveTab(1, WorkspaceFixtures.aberrant.id, .terminal(TerminalSession(launcher: WorkspaceFixtures.claude.id)),
                title: "Claude · plan"),
        liveTab(2, WorkspaceFixtures.aberrant.id, .pullRequest(PullRequestFixtures.open.pullRequest.summary.ref),
                title: PullRequestFixtures.open.pullRequest.summary.title),
        liveTab(3, WorkspaceFixtures.aberrant.id, .pullRequest(PullRequestFixtures.merged.pullRequest.summary.ref),
                title: PullRequestFixtures.merged.pullRequest.summary.title),
        liveTab(4, WorkspaceFixtures.docs.id, .file(RepoPath(rawValue: "docs/README.md"))),
    ]

    static let tabStripLiveProjectColors = Dictionary(
        uniqueKeysWithValues: [WorkspaceFixtures.aberrant, WorkspaceFixtures.docs].map { ($0.id, $0.color) }
    )

    static let tabStripLivePullRequestStates = Dictionary(
        uniqueKeysWithValues: [PullRequestFixtures.open, PullRequestFixtures.merged]
            .map { ($0.pullRequest.summary.ref, $0.pullRequest.summary.state) }
    )

    static var tabStripLiveMenuItems: [AberrantCommand: NSMenuItem] {
        var items: [AberrantCommand: NSMenuItem] = [
            .newTerminal: liveMenuItem("New Terminal", key: "t"),
            .closeTab: liveMenuItem("Close Tab", key: "w"),
        ]
        for position in 1...9 {
            items[.selectTab(position)] = liveMenuItem("Select Tab \(position)", key: "\(position)")
        }
        return items
    }

    private static func liveMenuItem(_ title: String, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: key)
        item.keyEquivalentModifierMask = .command
        return item
    }

    private static func liveTab(
        _ number: UInt8, _ project: ProjectID, _ content: AberrantCore.TabContent, title: String? = nil
    ) -> AberrantCore.Tab {
        AberrantCore.Tab(
            id: TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0x11, number))),
            project: project, content: content, titleOverride: title
        )
    }
}

private struct TabStripLiveGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let tabs = GalleryScene.tabStripLiveTabs
        VStack(alignment: .leading, spacing: 10) {
            Text("Project colour, open PR and merged PR")
            strip(tabs, selection: tabs[0].id)
            Text("Another project's colour")
            strip(tabs, selection: tabs[3].id)
        }
        .environment(\.aberrantMenuItems, GalleryScene.tabStripLiveMenuItems)
        .textStyle(.caption)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.background.swiftUIColor)
    }

    private func strip(_ tabs: [AberrantCore.Tab], selection: TabID) -> some View {
        TabStripView(
            tabs: tabs, selectedTab: selection, projectColors: GalleryScene.tabStripLiveProjectColors,
            pullRequestStates: GalleryScene.tabStripLivePullRequestStates,
            onSelect: { _ in }, onClose: { _ in }, onNewTab: {}
        )
    }
}
