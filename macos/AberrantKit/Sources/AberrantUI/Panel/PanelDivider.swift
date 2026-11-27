import AberrantCore
import SwiftUI

public struct PanelDivider: View {
    static let height: CGFloat = 7

    private let split: Double
    private let onAdjust: ((Double) -> Void)?
    @Environment(\.chromeTheme) private var chrome
    @FocusState private var focused: Bool
    @State private var hovered = false

    public init() {
        self.split = 0
        self.onAdjust = nil
    }

    init(split: Double, onAdjust: @escaping (Double) -> Void) {
        self.split = split
        self.onAdjust = onAdjust
    }

    public var body: some View {
        if let onAdjust {
            bar(active: hovered || focused)
                .contentShape(Rectangle())
                .modifier(PanelResizePointer())
                .onHover { hovered = $0 }
                .focusable()
                .focused($focused)
                .onMoveCommand { direction in
                    switch direction {
                    case .up: onAdjust(-0.05)
                    case .down: onAdjust(0.05)
                    default: break
                    }
                }
                .accessibilityLabel("Panel divider")
                .accessibilityValue(split.formatted(.percent.precision(.fractionLength(0))))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: onAdjust(0.05)
                    case .decrement: onAdjust(-0.05)
                    @unknown default: break
                    }
                }
        } else {
            bar(active: false)
        }
    }

    private func bar(active: Bool) -> some View {
        // The mocks centre each 1 pt rule on the divider's edge, so half of it overlaps the area beside it.
        chrome.background.swiftUIColor
            .overlay(alignment: .top) { chrome.border.swiftUIColor.frame(height: 1).offset(y: -0.5) }
            .overlay(alignment: .bottom) { chrome.border.swiftUIColor.frame(height: 1).offset(y: 0.5) }
            .overlay {
                Capsule().fill((active ? chrome.accent : chrome.raised).swiftUIColor).frame(width: 28, height: 3)
            }
            .frame(height: Self.height)
    }
}

private struct PanelResizePointer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.pointerStyle(.rowResize)
        } else {
            content
        }
    }
}
