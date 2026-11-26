import ResonantCore
import SwiftUI

public struct RightPanelView<Upper: View, Lower: View>: View {
    private let state: PanelState
    private let upper: (Bool) -> Upper
    private let lower: (Bool) -> Lower
    @Environment(\.chromeTheme) private var chrome

    public init(
        state: PanelState,
        @ViewBuilder upper: @escaping (Bool) -> Upper,
        @ViewBuilder lower: @escaping (Bool) -> Lower
    ) {
        self.state = state
        self.upper = upper
        self.lower = lower
    }

    public var body: some View {
        if state.isOpen {
            VStack(alignment: .leading, spacing: 0) {
                upper(state.collapsed.contains(.upper))
                PanelDivider()
                lower(state.collapsed.contains(.lower))
            }
            .frame(width: state.width)
            .foregroundStyle(chrome.foreground.swiftUIColor)
            .background(chrome.surface.swiftUIColor)
        }
    }
}
