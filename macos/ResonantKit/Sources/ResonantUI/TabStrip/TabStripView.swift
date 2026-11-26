import ResonantCore
import SwiftUI

public struct TabStripView: View {
    static let rowHeight: CGFloat = 38

    private let tabs: [ResonantCore.Tab]
    private let selectedTab: TabID?
    private let onSelect: (TabID) -> Void
    private let onClose: (TabID) -> Void
    private let onNewTab: () -> Void
    @Environment(\.chromeTheme) private var chrome

    public init(
        tabs: [ResonantCore.Tab], selectedTab: TabID?, onSelect: @escaping (TabID) -> Void,
        onClose: @escaping (TabID) -> Void, onNewTab: @escaping () -> Void
    ) {
        self.tabs = tabs
        self.selectedTab = selectedTab
        self.onSelect = onSelect
        self.onClose = onClose
        self.onNewTab = onNewTab
    }

    public var body: some View {
        HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                tabItems.fixedSize(horizontal: true, vertical: false)
                overflowingTabs
            }
            Button(action: onNewTab) {
                Image(systemName: "plus")
                    .frame(width: 34, height: Self.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New tab")
            .help("New tab")
        }
        .frame(height: Self.rowHeight)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
        .accessibilityIdentifier(AccessibilityID.tabStrip)
    }

    private var tabItems: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.id) { tab in
                TabItemView(
                    tab: tab, isSelected: tab.id == selectedTab,
                    onSelect: { onSelect(tab.id) }, onClose: { onClose(tab.id) }
                )
                .frame(maxWidth: 220)
                .id(tab.id)
            }
        }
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
