import SwiftUI

public struct PanelLoader<Content: View>: View {
    private let isCollapsed: Bool
    private let content: () -> Content

    public init(isCollapsed: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.isCollapsed = isCollapsed
        self.content = content
    }

    public var body: some View {
        if !isCollapsed {
            content()
        }
    }
}
