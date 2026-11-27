import AppKit
import AberrantCore
import SwiftUI

extension GalleryScene {
    public static let actionsScenes = [
        GalleryScene("actions", size: CGSize(width: 340, height: 104)) { ActionsGalleryView(theme: $0) },
    ]

    static var actionMenuItems: [AberrantCommand: NSMenuItem] {
        [
            .launch(WorkspaceFixtures.claude.id): actionMenuItem("Launch Claude", key: "c", modifiers: [.shift, .command]),
            .launch(WorkspaceFixtures.codex.id): actionMenuItem("Launch Codex", key: "x", modifiers: [.shift, .command]),
            .cycleTheme: actionMenuItem("Cycle theme", key: "k", modifiers: [.option, .command]),
        ]
    }

    private static func actionMenuItem(
        _ title: String, key: String, modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}

private struct ActionsGalleryView: View {
    let theme: GalleryTheme

    var body: some View {
        let launchers = [WorkspaceFixtures.claude, WorkspaceFixtures.codex]
        let pair = ThemePair(ghostty: theme.name, claude: theme.rawValue)
        VStack(alignment: .leading, spacing: 12) {
            ActionButtonsView(launchers: launchers, theme: pair, iconsOnly: false) { _ in }
            ActionButtonsView(launchers: launchers, theme: pair, iconsOnly: true, panelOpen: true) { _ in }
        }
        .environment(\.aberrantMenuItems, GalleryScene.actionMenuItems)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.chrome.surface.swiftUIColor)
    }
}
