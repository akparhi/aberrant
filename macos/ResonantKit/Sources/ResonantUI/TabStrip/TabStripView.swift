import ResonantCore
import SwiftUI

public struct TabStripView: View {
    static let rowHeight: CGFloat = 38
    /// The mock leaves 1 pt of strip between tabs and before the new-tab button.
    private static let gap: CGFloat = 1
    /// The PR tab in xsBUs truncates its title at this width.
    private static let maxTabWidth: CGFloat = 257
    /// `ResonantCommand.selectTab` covers positions 1 to 9.
    private static let numberedTabCount = 9

    private let tabs: [ResonantCore.Tab]
    private let selectedTab: TabID?
    private let projectColors: [ProjectID: ProjectColor]
    private let pullRequestStates: [PullRequestRef: PullRequestState]
    private let onSelect: (TabID) -> Void
    private let onClose: (TabID) -> Void
    private let onNewTab: () -> Void
    @Environment(\.chromeTheme) private var chrome
    @Environment(\.resonantMenuItems) private var menuItems

    public init(
        tabs: [ResonantCore.Tab], selectedTab: TabID?,
        projectColors: [ProjectID: ProjectColor] = [:], pullRequestStates: [PullRequestRef: PullRequestState] = [:],
        onSelect: @escaping (TabID) -> Void, onClose: @escaping (TabID) -> Void, onNewTab: @escaping () -> Void
    ) {
        self.tabs = tabs
        self.selectedTab = selectedTab
        self.projectColors = projectColors
        self.pullRequestStates = pullRequestStates
        self.onSelect = onSelect
        self.onClose = onClose
        self.onNewTab = onNewTab
    }

    public var body: some View {
        HStack(spacing: Self.gap) {
            ViewThatFits(in: .horizontal) {
                tabItems.fixedSize(horizontal: true, vertical: false)
                overflowingTabs
            }
            Button(action: onNewTab) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 34, height: Self.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New tab")
            .help(TabStripTooltip.text("New tab", command: .newTerminal, menuItems: menuItems))
        }
        .frame(height: Self.rowHeight)
        .foregroundStyle(chrome.faintForeground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
        .accessibilityIdentifier(AccessibilityID.tabStrip)
    }

    private var tabItems: some View {
        HStack(spacing: Self.gap) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                TabItemView(
                    tab: tab, isSelected: tab.id == selectedTab, decoration: decoration(of: tab, at: index),
                    onSelect: { onSelect(tab.id) }, onClose: { onClose(tab.id) }
                )
                .frame(maxWidth: Self.maxTabWidth)
                .id(tab.id)
            }
        }
    }

    private func decoration(of tab: ResonantCore.Tab, at index: Int) -> TabItemView.Decoration {
        let pullRequestState: PullRequestState? = if case .pullRequest(let ref) = tab.content {
            pullRequestStates[ref]
        } else {
            nil
        }
        return TabItemView.Decoration(
            projectColor: projectColors[tab.project], pullRequestState: pullRequestState,
            position: index < Self.numberedTabCount ? index + 1 : nil
        )
    }

    private var overflowingTabs: some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    tabItems.fixedSize(horizontal: true, vertical: false)
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    if let selectedTab { scroll.scrollTo(selectedTab) }
                }
                .onChange(of: selectedTab) { selected in
                    if let selected { scroll.scrollTo(selected) }
                }
            }
            Menu {
                ForEach(tabs, id: \.id) { tab in
                    Button(tab.tabStripTitle) { onSelect(tab.id) }
                }
            } label: {
                Image(systemName: "ellipsis.circle.fill")
                    .frame(width: 28, height: Self.rowHeight)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("All tabs")
            .help("All tabs")
        }
    }
}
