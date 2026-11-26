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
                Circle()
                    .strokeBorder(chrome.mutedForeground.swiftUIColor.opacity(0.75), lineWidth: size * 0.14)
                    .frame(width: size * 0.65, height: size * 0.65)
            case .working:
                WorkingSpinner(size: size, color: chrome.accent.swiftUIColor)
            case .needsInput:
                let color = chrome.attention.swiftUIColor
                Circle().fill(color.opacity(0.28))
                    .overlay {
                        Circle().fill(color).frame(width: size * 0.5, height: size * 0.5)
                    }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: Text {
        switch status {
        case .idle: Text("Idle")
        case .working: Text("Working")
        case .needsInput: Text("Needs input")
        }
    }
}

private struct WorkingSpinner: View {
    let size: CGFloat
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinning = false

    var body: some View {
        let lineWidth = size * 0.19
        let rotation = spinning && !reduceMotion ? 360.0 : 0.0
        Circle()
            .strokeBorder(color.opacity(0.2), lineWidth: lineWidth)
            .overlay {
                Circle().trim(from: 0, to: 0.66)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .padding(lineWidth / 2)
                    .rotationEffect(.degrees(rotation - 90))
                    .animation(reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: rotation)
            }
            .onAppear { spinning = true }
    }
}
