import AppKit
import ResonantCore
@testable import ResonantUI
import SwiftUI
import Testing

@MainActor
struct TabstripLiveTests {
    private let theme = GalleryTheme.oldestHouse
    private let teal = ThemeColor(hex: 0x14B8A6)

    @Test func selectedTabTakesItsProjectColour() throws {
        let tab = GalleryScene.tabStripLiveTabs[0]
        let coloured = try topEdge(of: strip([tab], selected: tab, projectColors: [tab.project: .named("teal")]))
        #expect(matches(coloured, teal), "The selected tab is underlined in its project colour")

        let plain = try topEdge(of: strip([tab], selected: tab))
        #expect(matches(plain, theme.chrome.accent), "Without a project colour the theme accent stays")
    }

    @Test func pullRequestTabShowsItsState() throws {
        let tab = GalleryScene.tabStripLiveTabs[2]
        let ref = PullRequestFixtures.merged.pullRequest.summary.ref
        let live = try iconPixels(of: strip([tab], selected: nil, pullRequestStates: [ref: .merged]))
        #expect(live.contains { matches($0, theme.chrome.merged) }, "A merged PR tab draws the merged icon")

        let unknown = try iconPixels(of: strip([tab], selected: nil))
        #expect(!unknown.contains { matches($0, theme.chrome.merged) }, "An unknown state draws no PR icon")
    }

    @Test func tooltipsNameTheConfiguredShortcut() throws {
        let items = GalleryScene.tabStripLiveMenuItems
        let command = String(UnicodeScalar(0x2318)!)
        let tabs = GalleryScene.tabStripLiveTabs
        let help = tabs.enumerated().map { index, tab in
            TabStripTooltip.text(tab.tabStripTitle, command: .selectTab(index + 1), menuItems: items)
        } + [
            TabStripTooltip.text("Close tab", command: .closeTab, menuItems: items),
            TabStripTooltip.text("New tab", command: .newTerminal, menuItems: items),
        ]
        for text in help { print("tabstrip-live tooltip: \(text)") }
        #expect(help == [
            "Claude · plan (\(command)1)",
            "#42 · Preserve cursor position when reloading notes (\(command)2)",
            "#38 · Load project icons on demand (\(command)3)",
            "README.md (\(command)4)",
            "Close tab (\(command)W)",
            "New tab (\(command)T)",
        ])

        try #require(items[.selectTab(1)]).keyEquivalent = "j"
        #expect(TabStripTooltip.text("Claude · plan", command: .selectTab(1), menuItems: items) == "Claude · plan (\(command)J)",
                "The tooltip follows a rebound shortcut")
        #expect(TabStripTooltip.text("Claude · plan", command: .selectTab(1), menuItems: [:]) == "Claude · plan")
    }

    private func strip(
        _ tabs: [ResonantCore.Tab], selected: ResonantCore.Tab?, projectColors: [ProjectID: ProjectColor] = [:],
        pullRequestStates: [PullRequestRef: PullRequestState] = [:]
    ) -> GalleryScene {
        GalleryScene("tabstrip-live-test", size: CGSize(width: 240, height: 38)) { _ in
            TabStripView(tabs: tabs, selectedTab: selected?.id, projectColors: projectColors,
                         pullRequestStates: pullRequestStates, onSelect: { _ in }, onClose: { _ in }, onNewTab: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func bitmap(_ scene: GalleryScene) throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(data: GalleryRenderer.png(for: scene, theme: theme)))
    }

    private func topEdge(of scene: GalleryScene) throws -> NSColor {
        let image = try bitmap(scene)
        return try #require(image.colorAt(x: image.pixelsWide / 10, y: 0)?.usingColorSpace(.sRGB))
    }

    private func iconPixels(of scene: GalleryScene) throws -> [NSColor] {
        let image = try bitmap(scene)
        let scale = CGFloat(image.pixelsWide) / scene.size.width
        let xs = Int(8 * scale)..<Int(32 * scale)
        let ys = Int(8 * scale)..<Int(30 * scale)
        return xs.flatMap { x in ys.compactMap { y in image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) } }
    }

    private func matches(_ color: NSColor, _ expected: ThemeColor) -> Bool {
        abs(color.redComponent * 255 - CGFloat(expected.red)) < 12
            && abs(color.greenComponent * 255 - CGFloat(expected.green)) < 12
            && abs(color.blueComponent * 255 - CGFloat(expected.blue)) < 12
    }
}
