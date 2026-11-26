import ResonantCore
import SwiftUI

public struct StatusIndicatorView: View {
    private let status: AgentStatus
    private let size: CGFloat
    @Environment(\.chromeTheme) private var chrome

    public init(status: AgentStatus, size: CGFloat = 10) {
        self.status = status
        self.size = size
    }

    public var body: some View {
        Group {
            switch status {
            case .idle:
                Circle().strokeBorder(chrome.mutedForeground.swiftUIColor)
                    .accessibilityLabel("Idle")
            case .working:
                Circle().trim(from: 0, to: 0.75).stroke(chrome.accent.swiftUIColor, lineWidth: 2)
                    .accessibilityLabel("Working")
            case .needsInput:
                Circle().fill(chrome.attention.swiftUIColor)
                    .accessibilityLabel("Needs input")
            }
        }
        .frame(width: size, height: size)
    }
}
