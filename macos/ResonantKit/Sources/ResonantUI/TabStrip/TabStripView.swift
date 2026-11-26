import ResonantCore
import SwiftUI

public struct TabStripView: View {
    private let tabs: [ResonantCore.Tab]
    private let selectedTab: TabID?
    private let onSelect: (TabID) -> Void
    private let onClose: (TabID) -> Void
    private let onNewTab: () -> Void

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
        HStack(spacing: 4) {
            ForEach(tabs, id: \.id) { tab in
                TabItemView(
                    tab: tab, isSelected: tab.id == selectedTab,
                    onSelect: { onSelect(tab.id) }, onClose: { onClose(tab.id) }
                )
            }
            Button("+", action: onNewTab).accessibilityLabel("New tab")
        }
        .accessibilityIdentifier(AccessibilityID.tabStrip)
    }
}
