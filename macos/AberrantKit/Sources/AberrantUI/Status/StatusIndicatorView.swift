import AberrantCore
import SwiftUI

/// The mock's status glyph: a 12 pt cell holding an arc (working), a haloed dot (needs input) or a hollow ring (idle).
/// Ring widths come from the mock's inner radii: 0.62 of the outer for the arc and its track, 0.6 for the idle ring.
/// The working arc sweeps 250° clockwise from 12 o'clock with flat ends.
public struct StatusIndicatorView: View {
    private let status: AgentStatus
    private let size: CGFloat
    @Environment(\.chromeTheme) private var chrome

    public init(status: AgentStatus, size: CGFloat = 12) {
        self.status = status
        self.size = size
    }

    public var body: some View {
        ZStack {
            switch status {
            case .idle:
                let diameter = size * 2 / 3
                Circle()
                    .strokeBorder(chrome.faintForeground.swiftUIColor, lineWidth: diameter / 2 * (1 - 0.6))
                    .frame(width: diameter, height: diameter)
            case .working:
                WorkingSpinner(size: size, track: chrome.border.swiftUIColor, arc: chrome.accent.swiftUIColor)
            case .needsInput:
                let color = chrome.attention.swiftUIColor
                Circle().fill(color.opacity(0.28))
                    .overlay {
                        Circle().fill(color).frame(width: size * 0.5, height: size * 0.5)
                    }
            }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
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
    let track: Color
    let arc: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinning = false

    var body: some View {
        let lineWidth = size / 2 * (1 - 0.62)
        let rotation = spinning && !reduceMotion ? 360.0 : 0.0
        Circle()
            .strokeBorder(track, lineWidth: lineWidth)
            .overlay {
                Circle().trim(from: 0, to: 250.0 / 360)
                    .stroke(arc, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .padding(lineWidth / 2)
                    .rotationEffect(.degrees(rotation - 90))
                    .animation(reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: rotation)
            }
            .onAppear { spinning = true }
    }
}
