import AberrantCore
import SwiftUI

public struct TabStripView: View {
    static let rowHeight: CGFloat = 38
    /// The mock leaves 1 pt of strip between tabs and before the new-tab button.
    private static let gap: CGFloat = 1
    /// The PR tab in xsBUs truncates its title at this width.
    private static let maxTabWidth: CGFloat = 257
    /// `AberrantCommand.selectTab` covers positions 1 to 9.
    private static let numberedTabCount = 9

    private let tabs: [AberrantCore.Tab]
    private let selectedTab: TabID?
    private let projectColors: [ProjectID: ProjectColor]
    private let pullRequestStates: [PullRequestRef: PullRequestState]
    private let onSelect: (TabID) -> Void
    private let onClose: (TabID) -> Void
    private let onNewTab: () -> Void
    @Environment(\.chromeTheme) private var chrome
    @Environment(\.aberrantMenuItems) private var menuItems
    @State private var tabsWidth: CGFloat = 0
    /// Measured with the menu included, so showing the menu cannot keep tabs that fit without it overflowing.
    @State private var tabsAndMenuWidth: CGFloat = 0

    public init(
        tabs: [AberrantCore.Tab], selectedTab: TabID?,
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
            HStack(spacing: 0) {
                scrollingTabs
                if tabsWidth > tabsAndMenuWidth + 0.5 { allTabsMenu }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { tabsAndMenuWidth = $0 }
            Button(action: onNewTab) {
                Image(systemName: "plus")
                    .font(.system(size: 14.5, weight: .bold))
                    // SF centres the glyph's box, not its ink: the plus sits half a point below the 38 pt row's centre.
                    .offset(y: -0.5)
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
                // The scroll view takes the strip's identifier for itself, so the tabs inside it need their own.
                .accessibilityIdentifier(AccessibilityID.tabStrip)
            }
        }
    }

    private func decoration(of tab: AberrantCore.Tab, at index: Int) -> TabItemView.Decoration {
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

    /// The only copy of the tabs: `ViewThatFits` builds every candidate, and a project switch rebuilds them all.
    private var scrollingTabs: some View {
        UpToIdealWidth {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    tabItems.fixedSize(horizontal: true, vertical: false)
                        .onGeometryChange(for: CGFloat.self, of: \.size.width) { tabsWidth = $0 }
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    if let selectedTab { scroll.scrollTo(selectedTab) }
                }
                .onChange(of: selectedTab) { selected in
                    if let selected { scroll.scrollTo(selected) }
                }
            }
        }
    }

    private var allTabsMenu: some View {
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

/// Takes the proposed width up to the view's ideal width, so tabs that fit hug their content and the rest scroll.
private struct UpToIdealWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let ideal = view.sizeThatFits(.unspecified).width
        return view.sizeThatFits(ProposedViewSize(width: min(ideal, proposal.width ?? ideal), height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
